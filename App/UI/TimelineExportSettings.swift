// Export settings beside Save: the button left of Save names the resolution ("1080p ▾"); a tap opens a panel in the
// Inspector (the arrow turns up) with Resolution, Frame rate and Bitrate (Mbps), each a
// slider with its caption at the right, and the estimated file size under them. Another tap on the button, the
// Inspector's Done, or Save closes it.
//
// It writes the project's settings (ProjectStore.VideoSettings: `quality`, which Plan › Size and quality writes too,
// `exportFPS` and `exportMbps`), so the two places always agree; the render reads them (Exporter, ExportSettings).
//
// Three tabs at the top, Video, GIF and Sound only: with GIF or Sound only picked the button says so, the video's rows
// give way to the GIF's or to what Save does, and the estimate is that file's size.
import SwiftUI
import AVFoundation
import VideoAgentCore

/// The button left of Save: the resolution and an arrow, up while the panel is open.
struct ExportSettingsButton: View {
  let store: ProjectStore
  @Binding var open: Bool
  /// This editor, to the project's sound save sheet (SoundSave): the sheet shows in one editor.
  @State private var host = UUID()

  var body: some View {
    Button { withAnimation(.easeInOut(duration: 0.2)) { open.toggle() } } label: {
      HStack(spacing: 3) {
        Text(shown)
          .font(.system(size: 11, weight: .medium))
          .lineLimit(1)
          .fixedSize(horizontal: true, vertical: false)
        Image(systemName: open ? "arrowtriangle.up.fill" : "arrowtriangle.down.fill")
          .font(.system(size: 6))
      }
      .foregroundStyle(MacTheme.textPrimary)
      .padding(.horizontal, 9)
      .padding(.vertical, 0)
      .frame(height: 24)
      .background((open ? MacTheme.accent.opacity(0.28) : MacTheme.buttonBg),
                  in: RoundedRectangle(cornerRadius: 5))
    }
    .fixedSize(horizontal: true, vertical: false)
    .buttonStyle(.plain)
    .accessibilityLabel("Export settings")
    .accessibilityValue(accessibilityValueText)
    .accessibilityIdentifier("timeline.exportSettings")
    // GIF and Sound only are for one visit to the editor: it opens on Video, so Save saves the edit unless one is picked now
    .onAppear { store.exportKind = .video; store.soundSave.mounted(host); store.gifSave.mounted(host) }
    .onDisappear { store.soundSave.unmounted(host); store.gifSave.unmounted(host) }
    // the made sound file's save sheet, and the saved GIF's Share (the button is in the top bar for as long as the editor is open)
    .soundSaveSheet(store.soundSave, host: host)
    .gifSavedAlert(store.gifSave, host: host)
    #if DEBUG
    .background { SoundInfoProbe(sound: store.soundSave) }
    .background { GIFInfoProbe(gif: store.gifSave) }
    #endif
  }

  private var shown: String {
    switch store.exportKind {
    case .video:
      let res = Self.label(store.settings)
      return res
    case .gif: return "GIF"
    case .sound: return ExportSoundRow.title
    }
  }

  /// Keeps resolution / export-kind accessibilityValue ("1080p", "720p", "GIF", "Sound only") stable for VoiceOver & UI tests.
  private var accessibilityValueText: String {
    switch store.exportKind {
    case .video: Self.label(store.settings)
    case .gif: "GIF"
    case .sound: ExportSoundRow.title
    }
  }

  static func label(_ s: ProjectStore.VideoSettings) -> String {
    s.isCustom ? "Custom" : (ProjectStore.Quality(rawValue: s.quality) ?? .standard).stop
  }
}

/// The panel: Video's rows, with one switch (HDR); or the GIF's rows; or, under Sound only, what Save makes.
struct ExportSettingsPanel: View {
  let store: ProjectStore
  /// The edit being edited: its length (the size estimate) and its format (the picture's size).
  let seconds: Double
  let format: EditDocument.Format
  /// Whether the edit shows HDR footage: the HDR switch is shown only then (an edit with none saves the same either way).
  var showsHDRFootage: () async -> Bool = { false }
  /// What Super resolution adds to the save at these settings, timed on this device (nil: nothing).
  var superResolutionCost: () async -> SuperResolutionCost? = { nil }
  var openCover: (() -> Void)? = nil
  /// True when embedded inside MacExportDialog (which already renders bitrate presets, VBR/CBR & destination controls).
  var embeddedInDesktopDialog: Bool = false
  /// Something was changed: the editor renders again when it closes.
  let changed: () -> Void
  @State private var resolution = 2.0
  @State private var fps = 2.0
  @State private var bitrate = 1.0
  @State private var explaining = false
  /// What might stop the export (the encoder's "no", too little room), worked out off the main thread a moment after the
  /// settings stop changing; a warning only, Save still tries.
  @State private var warning: String?
  @State private var hdrFootage = false
  @State private var superCost: SuperResolutionCost?

  private var settings: ProjectStore.VideoSettings { store.settings }
  private var export: ExportSettings { settings.export(format: format) }
  private var kind: ProjectStore.ExportKind { store.exportKind }
  private var warningKey: String {
    switch kind {
    case .video: "\(export.width)x\(export.height)@\(export.fps)/\(export.videoBitsPerSecond)/\(Int(seconds * 10))"
    case .gif: "gif"
    case .sound: "sound/\(Int(seconds * 10))"
    }
  }
  /// The file Save would make: the video at these settings, its GIF, or its sound on its own.
  private var estimate: String {
    switch kind {
    case .video: ExportSettings.sizeText(export.estimatedBytes(seconds: seconds))
    case .gif: ExportSettings.sizeText(store.gifSettings.estimatedBytes(seconds: seconds, width: format.width, height: format.height))
    case .sound: SoundExport.sizeText(SoundExport.estimatedBytes(seconds: seconds))
    }
  }

  private var etaText: String {
    guard kind == .video, seconds > 0 else { return "" }
    let eta = export.estimatedRenderSeconds(seconds: seconds)
    if eta >= 60 { return " · ~\(eta / 60)m \(eta % 60)s" }
    return " · ~\(eta)s"
  }

  var body: some View {
    VStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          ExportKindTabs(store: store)
          if kind == .sound {
            ExportSoundRow()
          } else if kind == .gif {
            ExportGIFRows(store: store, seconds: seconds, format: format)
          } else {
            if settings.isCustom { customRow } else { resolutionRow }
            frameRateRow
            if !embeddedInDesktopDialog {
              bitrateRow
            }
            if hdrFootage { hdrRow }
          }
          estimateFooter
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 24)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
      }
      .scrollBounceBehavior(.basedOnSize)
    }
    .background(VA.bg)
    .onAppear(perform: load)
    .task(id: warningKey) {
      let (e, s, folder, sound) = (export, seconds, store.dir, kind == .sound)
      // (a GIF is small and checks its own room when it's made)
      if kind == .gif { warning = nil; return }
      try? await Task.sleep(for: .milliseconds(350))       // not on every step of a drag
      guard !Task.isCancelled else { return }
      let found = await Task.detached { sound ? Exporter.soundWarning(seconds: s) : Exporter.exportWarning(seconds: s, export: e, folder: folder) }.value
      if !Task.isCancelled { warning = found }
      let cost = sound ? nil : await superResolutionCost()
      if !Task.isCancelled { superCost = cost }
    }
    .onChange(of: store.settings) { load() }           // Plan's sheet or a test changed it
    .task(id: Int(seconds * 10)) { hdrFootage = await showsHDRFootage() }
    .alert("Resolution", isPresented: $explaining) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("How sharp the saved video is, counted along its shorter side: 1080p is 1080 × 1920 for a tall video. Above your footage's own size the picture is scaled up, which makes the file bigger but no sharper (a clip's Video quality › Super resolution makes a sharper copy). You can also set it in Plan › Size and quality.")
    }
  }

  private var estimateFooter: some View {
    VStack(spacing: 6) {
      Divider().overlay(VA.ink.opacity(0.25))
      Text(seconds > 0
           ? "~\(estimate)\(etaText)"
           : "Add a clip to see the file size")
        .font(.footnote.weight(.semibold).monospacedDigit())
        .foregroundStyle(VA.text)
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .accessibilityIdentifier("export.estimate")
      if let warning { Text(warning).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center).frame(maxWidth: .infinity)
          .accessibilityIdentifier("export.problem") }
      if kind == .video, let superCost, superCost.frames > 0 || superCost.photos > 0 {
        Text("Super resolution adds \(superCost.words) to this save.").font(.footnote).foregroundStyle(VA.dim)
          .multilineTextAlignment(.center).frame(maxWidth: .infinity)
          .accessibilityIdentifier("export.superResolution")
      }
    }
  }

  private func load() {
    let e = export
    resolution = Double(ExportSettings.shortSides.firstIndex(of: e.shortSide) ?? 2)
    fps = Double(ExportSettings.frameRates.firstIndex(of: e.fpsStop) ?? 2)
    bitrate = ExportSettings.sliderPosition(mbps: e.chosenMbps.map(Double.init) ?? e.recommendedMbps)
  }

  private func save(_ edit: (inout ProjectStore.VideoSettings) -> Void) {
    var s = store.settings
    edit(&s)
    guard s != store.settings else { return }
    store.settings = s
    store.saveMeta()
    changed()
  }

  // MARK: rows

  private var resolutionRow: some View {
    let q = ProjectStore.Quality(shortSide: export.shortSide)
    let caption = export.clamped ? "Saves at \(export.width) × \(export.height), the largest for this shape" : Self.resolutionCaption(q)
    return row(title: "Resolution", help: true, caption: caption, id: "resolution") {
      StopSlider(value: $resolution, labels: ProjectStore.Quality.allCases.map(\.stop), ids: ExportSettings.shortSides.map(String.init),
                 name: "Resolution", spoken: { ProjectStore.Quality.allCases[min(max(Int($0.rounded()), 0), 4)].stop }) { p in
        let q = ProjectStore.Quality.allCases[min(max(Int(p.rounded()), 0), 4)]
        save { $0.quality = q.rawValue; $0.qualityPicked = true; $0.qualityAutoMatched = nil }
      }
    }
  }

  private var customRow: some View {
    row(title: "Resolution", help: false, caption: "\(settings.customWidth) × \(settings.customHeight), a custom size", id: "resolution") {
      Text("A custom size saves at exactly that size. Change it in Plan › Size and quality.")
        .font(.footnote).foregroundStyle(VA.dim)
    }
  }

  private var frameRateRow: some View {
    row(title: "Frame rate", help: false, caption: export.fpsChosen || export.fps == export.fpsStop ? Self.frameRateCaption(export.fpsStop) : "The edit's own (\(export.fps))", id: "frameRate") {
      StopSlider(value: $fps, labels: ExportSettings.frameRates.map(String.init), ids: ExportSettings.frameRates.map(String.init),
                 name: "Frame rate", spoken: { "\(ExportSettings.frameRates[min(max(Int($0.rounded()), 0), 4)]) frames a second" }) { p in
        let rate = ExportSettings.frameRates[min(max(Int(p.rounded()), 0), 4)]
        // Only skip when the edit already matches this exact rate (allows non-standard edit FPS like 15 to explicitly choose 24).
        if !export.fpsChosen && rate == export.fps { return }
        save { $0.pickExportFPS(rate, editFPS: format.fps) }
      }
    }
  }

  private var bitrateRow: some View {
    let r = export.recommendedMbps
    let following = settings.exportMbps == nil && abs(bitrate - ExportSettings.sliderPosition(mbps: r)) < 0.001
    let live = following ? Int(r.rounded()) : ExportSettings.mbps(atSliderPosition: bitrate)
    // a chosen bitrate has a way back: Recommended, beside the caption
    let back: (() -> Void)? = settings.exportMbps == nil ? nil : { save { $0.followRecommendedBitrate() }; load() }
    return row(title: "Bitrate (Mbps)", help: false, caption: Self.bitrateCaption(live, recommended: r), id: "bitrate", recommended: back) {
      StopSlider(value: $bitrate, labels: ExportSettings.bitrateStops.map(String.init), ids: ExportSettings.bitrateStops.map(String.init),
                 continuous: true, name: "Bitrate", spoken: { "\(ExportSettings.mbps(atSliderPosition: $0)) megabits a second" }) { p in
        let landed = ExportSettings.released(p, recommendedMbps: r)
        bitrate = landed.position
        save { $0.pickExportMbps(landed.mbps) }
      }
    }
  }

  /// The HDR switch: off by default (Rec. 709 SDR) so mixed SDR and HDR timelines keep matched brightness; turning
  /// it on keeps HDR footage in HEVC 10-bit HLG.
  private var hdrRow: some View {
    let on = Binding(get: { settings.savesHDR }, set: { v in save { $0.exportHDR = v ? true : false } })
    return HStack(alignment: .center, spacing: 12) {
      VStack(alignment: .leading, spacing: 6) {
        Text("HDR").font(.body.weight(.medium)).foregroundStyle(VA.text)
        Text(settings.savesHDR ? "HEVC 10-bit HLG: brighter highlights and richer colour on HDR screens."
                               : "Rec. 709 SDR: consistent colour on any screen.")
          .font(.footnote).foregroundStyle(VA.dim).fixedSize(horizontal: false, vertical: true)
      }
      Spacer(minLength: 8)
      Toggle("HDR", isOn: on).labelsHidden().tint(VA.accent)
        .accessibilityIdentifier("export.hdr")
    }
  }

  private func row<Content: View>(title: String, help: Bool, caption: String, id: String, recommended: (() -> Void)? = nil,
                                  @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(title).font(.body.weight(.medium)).foregroundStyle(VA.text)
        if help {
          Button { explaining = true } label: { Image(systemName: "questionmark.circle").font(.footnote).foregroundStyle(VA.dim) }
            .accessibilityLabel("About resolution")
        }
        Spacer(minLength: 8)
        Text(caption).font(.footnote).foregroundStyle(VA.dim).multilineTextAlignment(.trailing).lineLimit(2)
          .accessibilityIdentifier("export.\(id).caption")
        if let recommended {
          Button("Recommended", action: recommended).font(.footnote.weight(.semibold)).tint(VA.gold)
            .accessibilityIdentifier("export.\(id).recommended")
        }
      }
      content()
    }
  }

  // MARK: captions

  static func resolutionCaption(_ q: ProjectStore.Quality) -> String {
    switch q {
    case .q480: "Smallest file, quickest to save"
    case .draft: "Good for sharing quickly"
    case .standard: "Sharp on phones and most screens"
    case .q1440: "Sharper, a bigger file"
    case .q4k: "Sharpest, the biggest file, slowest to save"
    }
  }
  static func frameRateCaption(_ fps: Int) -> String {
    switch fps {
    case 24: "A film look"
    case 25: "The TV rate in Europe"
    case 30: "The usual rate for social video"
    default: "Smoothest motion"
    }
  }
  static func bitrateCaption(_ mbps: Int, recommended: Double) -> String {
    switch ExportSettings.note(mbps: mbps, recommended: recommended) {
    case .saveSpace: "Smaller file (\(mbps))"
    case .recommended: "Recommended (\(mbps))"
    case .better: "Sharper picture (\(mbps))"
    }
  }
}

/// A slider with labelled stops under it: the line lit up to the knob, a small mark at each stop, a tap on a label or the
/// line goes there. Discrete ones land on a stop; a continuous one (Bitrate) anywhere between. `commit` runs when a drag
/// ends or a stop is tapped, with the position (0…stops−1).
struct StopSlider: View {
  @Binding var value: Double
  let labels: [String]
  let ids: [String]
  var continuous = false
  let name: String
  let spoken: (Double) -> String
  let commit: (Double) -> Void
  private let knob: CGFloat = 24
  /// Where the knob was when a drag began: a drag that ends where it started changes nothing.
  @State private var dragStart: Double?

  var body: some View {
    let last = Double(labels.count - 1)
    VStack(spacing: 10) {
      GeometryReader { g in
        let w = g.size.width - knob
        ZStack(alignment: .leading) {
          Capsule().fill(VA.ink.opacity(0.25)).frame(height: 3).padding(.horizontal, knob / 2)
          Capsule().fill(VA.gold).frame(width: knob / 2 + w * value / last, height: 3).padding(.leading, knob / 2)
            .frame(maxWidth: .infinity, alignment: .leading)
          ForEach(0..<labels.count, id: \.self) { i in
            Circle().fill(Double(i) <= value ? VA.gold : VA.ink.opacity(0.45)).frame(width: 4, height: 4)
              .offset(x: knob / 2 - 2 + w * Double(i) / last)
          }
          Circle().fill(.white).frame(width: knob, height: knob).shadow(color: .black.opacity(0.3), radius: 2, y: 1)
            .offset(x: w * value / last)
        }
        .frame(height: knob)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
          .onChanged { d in
            if dragStart == nil { dragStart = value }
            value = min(max((d.location.x - knob / 2) / max(w, 1) * last, 0), last)
          }
          .onEnded { _ in
            let from = dragStart ?? value
            dragStart = nil
            if !continuous { value = value.rounded() }
            let same = continuous ? ExportSettings.mbps(atSliderPosition: value) == ExportSettings.mbps(atSliderPosition: from) : value == from.rounded()
            if same { value = from } else { commit(value) }
          })
      }
      .frame(height: knob)
      .accessibilityElement()
      .accessibilityLabel(name)
      .accessibilityValue(spoken(value))
      .accessibilityAdjustableAction { direction in
        let step = 1.0
        value = min(max(direction == .increment ? (value + step).rounded(.down) : (value - step).rounded(.up), 0), last)
        commit(value)
      }
      GeometryReader { g in
        let w = g.size.width - knob
        ZStack(alignment: .topLeading) {
          ForEach(0..<labels.count, id: \.self) { i in
            Button { if value != Double(i) { value = Double(i); commit(value) } } label: {
              Text(labels[i]).font(.caption).foregroundStyle(VA.dim).fixedSize().frame(minWidth: 36, minHeight: 28)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("export.\(name.replacingOccurrences(of: " ", with: "")).\(ids[i])")
            .position(x: knob / 2 + w * Double(i) / last, y: 10)
          }
        }
      }
      .frame(height: 22)
    }
  }
}

#if DEBUG
/// UI tests only (-uiTestRenderInfo): the newest render's picture size, frame rate, length and bytes, as a label a test
/// reads ("1280x720 60fps 3.00s 4512345B 12.3s-render": the last render's time, -1 when it was reused), so a test can
/// check the saved video honours the export settings; and its sound's integrated loudness as dual-mono ("-9.7 LUFS"),
/// measured from the file.
struct RenderInfoProbe: View {
  @State private var info = ""
  @State private var loudness = ""
  private let exporter = Exporter.shared
  var body: some View {
    if ProcessInfo.processInfo.arguments.contains("-uiTestRenderInfo") {
      Text(loudness.isEmpty ? "none" : loudness).font(.system(size: 6)).opacity(0.02).allowsHitTesting(false)
        .accessibilityIdentifier("debug.renderLoudness")
        .task(id: exporter.latest) {
          guard let url = exporter.latest, let mono = try? await AudioDecoder.decodeMono(AVURLAsset(url: url), sampleRate: 48_000).samples,
                !mono.isEmpty else { loudness = ""; return }
          // (a stereo file reads 3 dB up as mono: AudioDecoder.stereoToOwnLevel)
          let k = AudioDecoder.stereoToOwnLevel(await AudioDecoder.channelCount(AVURLAsset(url: url)))
          let own = mono.map { $0 * k }
          loudness = String(format: "%.1f LUFS", Loudness.integrated([own, own]))
        }
      Text(info.isEmpty ? "none" : info).font(.system(size: 6)).opacity(0.02).allowsHitTesting(false)
        .accessibilityIdentifier("debug.renderInfo")
        .task(id: exporter.latest) {
          guard let url = exporter.latest else { info = ""; return }
          let asset = AVURLAsset(url: url)
          guard let v = try? await asset.loadTracks(withMediaType: .video).first,
                let size = try? await v.load(.naturalSize), let fps = try? await v.load(.nominalFrameRate),
                let seconds = try? await asset.load(.duration).seconds else { return }
          let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
          info = "\(Int(size.width))x\(Int(size.height)) \(Int(fps.rounded()))fps " + String(format: "%.2fs", seconds) + " \(bytes)B"
            + String(format: " %.1fs-render", exporter.last?.renderSeconds ?? -1)
        }
    }
  }
}
#endif
