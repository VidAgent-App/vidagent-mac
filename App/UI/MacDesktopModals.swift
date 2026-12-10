// The Mac editor's modal sheets, dialogs, preview thumbnails and player overlays, among them:
// - MacShortcutsSheet: 3-column categorized Mac keyboard shortcuts reference (⌘/)
// - MacCurveThumb: real plotted Bezier curve thumbnails for Speed › Curve presets
// - MacAnimThumb: visual directional/scale/fade/spin motion previews for Animation tiles
// - MacSafeZoneOverlay: 9:16 social media safe-zone overlay guides on the Player canvas
import AVFoundation
import SwiftUI
import VideoAgentCore

// MARK: - Desktop Export Bitrate & Companion Export Helpers

enum DesktopBitratePreset: String, CaseIterable, Identifiable {
  case lower, recommended, higher, customized
  var id: String { rawValue }
  var title: String {
    switch self {
    case .lower: "Lower"
    case .recommended: "Recommended"
    case .higher: "Higher"
    case .customized: "Customized"
    }
  }

  /// Target Mbps for `preset` (nil means follow the automatic recommendation).
  static func mbps(for preset: DesktopBitratePreset, recommendedMbps: Double, customKbps: Int) -> Int? {
    let lo = ExportSettings.bitrateRange.lowerBound
    let hi = ExportSettings.bitrateRange.upperBound
    switch preset {
    case .recommended:
      return nil
    case .lower:
      return min(hi, max(lo, Int((recommendedMbps * 0.65).rounded())))
    case .higher:
      let lifted = max(Int(recommendedMbps.rounded()) + 4, Int((recommendedMbps * 1.5).rounded()))
      return min(hi, max(lo, lifted))
    case .customized:
      let mbpsVal = Int((Double(max(1000, customKbps)) / 1000.0).rounded())
      return min(hi, max(lo, mbpsVal))
    }
  }

  /// Classifies an existing `chosenMbps` value back into its matching preset.
  static func preset(for chosenMbps: Int?, recommendedMbps: Double) -> DesktopBitratePreset {
    guard let chosenMbps else { return .recommended }
    if chosenMbps == mbps(for: .lower, recommendedMbps: recommendedMbps, customKbps: chosenMbps * 1000) { return .lower }
    if chosenMbps == mbps(for: .higher, recommendedMbps: recommendedMbps, customKbps: chosenMbps * 1000) { return .higher }
    return .customized
  }
}

enum DesktopBitrateRateControl: String, CaseIterable, Identifiable {
  case vbr = "VBR"
  case cbr = "CBR"
  var id: String { rawValue }
}

enum DesktopCaptionExportFormat: String, CaseIterable, Identifiable {
  case srt = "SRT"
  case txt = "TXT"
  var id: String { rawValue }

  /// Formats timed subtitle entries as a clean plain-text transcript (one cue per line).
  static func formatPlainText(_ entries: [Subtitles.Entry]) -> String {
    entries
      .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .joined(separator: "\n")
  }
}

enum MacExportDestination: String, CaseIterable, Identifiable {
  case files, photos, share
  var id: String { rawValue }
  var title: String {
    switch self {
    case .files: "Files"
    case .photos: "Photos"
    case .share: "Save & Share"
    }
  }
}

// MARK: - Desktop Export Modal

struct MacExportDialog: View {
  let model: TimelineEditorModel
  @Binding var isPresented: Bool
  let saving: Bool
  let estimating: Bool
  var inOutRange: (lo: Double, hi: Double)? = nil
  var exportingToFolder: Bool = false
  let onChanged: () -> Void
  let onOpenCover: () -> Void
  let onExport: () -> Void
  var onExportToFinder: ((Double, Double)?) -> Void = { _ in }
  var onExportToPhotos: ((Double, Double)?) -> Void = { _ in }
  var onClearInOut: (() -> Void)? = nil
  var onTrimTrailingAudio: (() -> Void)? = nil
  var onExportCoverPNG: () -> Void = {}
  var onExportAudio: () -> Void = {}
  var onExportCaptions: (DesktopCaptionExportFormat) -> Void = { _ in }

  @State private var draftTitle = ""
  @State private var exportRangeOnly = false
  @State private var bitratePreset: DesktopBitratePreset = .recommended
  @State private var customKbpsText = "16000"
  @State private var captionFormat: DesktopCaptionExportFormat = .srt
  /// Whether the edit shows HDR footage (asked when the dialog opens): the labels say HDR only then.
  @State private var hdrFootage = false
  @AppStorage("mac.exportRateControl") private var rateControlRaw = DesktopBitrateRateControl.vbr.rawValue
  @AppStorage("mac.exportCompleteSound") private var exportCompleteSound = false
  @AppStorage("mac.exportDestination") private var macDestinationRaw = MacExportDestination.files.rawValue
  private var macDestination: MacExportDestination {
    MacExportDestination(rawValue: macDestinationRaw) ?? .files
  }

  private var activeRange: (lo: Double, hi: Double)? {
    guard exportRangeOnly, !(macDestination == .share),
          let r = inOutRange, r.hi - r.lo > 0.05 else { return nil }
    return r
  }

  private var exportDuration: Double {
    if let r = activeRange { return max(0, r.hi - r.lo) }
    return model.cut.videoLength
  }

  private var currentExport: ExportSettings {
    model.store.settings.export(format: model.format)
  }

  private var codecLabel: String {
    Self.codecLabel(width: currentExport.width, height: currentExport.height, hdr: model.store.settings.savesHDR && hdrFootage)
  }

  private var colorSpaceLabel: String {
    Self.colorSpaceLabel(savesHDR: model.store.settings.savesHDR, showsHDRFootage: hdrFootage)
  }

  /// What the file is written as: HDR only when the switch is explicitly enabled and the edit shows HDR footage,
  /// as the renderer decides it (Renderer.savesHDR). An edit without any is saved SDR whatever the switch says.
  nonisolated static func colorSpaceLabel(savesHDR: Bool, showsHDRFootage: Bool) -> String {
    savesHDR && showsHDRFootage ? "HDR · Rec.2020" : "SDR · Rec.709"
  }

  /// The codec the renderer picks: HEVC above 1080p, and always for an HDR save (H.264 can't hold it).
  nonisolated static func codecLabel(width: Int, height: Int, hdr: Bool) -> String {
    hdr || width * height > 1920 * 1088 ? "HEVC (H.265)" : "H.264"
  }

  private var rateControlLabel: String {
    model.store.settings.savesConstantBitrate ? "CBR" : "VBR"
  }

  /// Export always starts on the full timeline even when timeline In/Out marks exist, so a stray `I`/`O` keypress
  /// never silently truncates an export. Users explicitly switch to Selected Range when they want a partial clip.
  nonisolated static func defaultExportRangeOnly(hasInOut: Bool) -> Bool { false }

  /// Plain warning shown inside the Export sheet whenever Selected Range is actively chosen.
  nonisolated static func rangeExportWarning(range: (lo: Double, hi: Double)?, fullDuration: Double) -> String? {
    guard let r = range, r.hi - r.lo > 0.05 else { return nil }
    let part = clockText(max(0, r.hi - r.lo))
    let full = clockText(max(0, fullDuration))
    return "Exporting \(part) of \(full) (\(clockText(r.lo)) – \(clockText(r.hi))). Switch to Full Timeline for the whole video."
  }

  /// Plain warning shown when non-SFX audio extends past the last visual clip (causing a black-screen tail on export).
  nonisolated static func trailingAudioWarning(pictureEnd: Double, trailingAudioSeconds: Double, hasActiveRange: Bool) -> String? {
    guard !hasActiveRange, pictureEnd > 0.05, trailingAudioSeconds >= 0.5 else { return nil }
    let secs = Int(trailingAudioSeconds.rounded())
    let over = String(format: "%02d:%02d", secs / 60, secs % 60)
    return "Audio runs \(over) past the last clip (black screen at end)."
  }

  private nonisolated static func clockText(_ seconds: Double) -> String {
    let t = Int(max(0, seconds).rounded(.down))
    return String(format: "%02d:%02d", t / 60, t % 60)
  }

  /// What Mac Export does with tracks hidden by the eye, so the behavior is stated where Export is started: nil with
  /// nothing hidden. (The Main Track's eye hides it in the preview only: no file leaves its picture out.)
  nonisolated static func hiddenTracksNote(rowsHidden: Bool, mainHidden: Bool) -> String? {
    var parts: [String] = []
    if rowsHidden {
      parts.append("Hidden tracks are left out of the exported MP4, and stay in your saved project.")
    }
    if mainHidden { parts.append("The hidden Main Track is still exported.") }
    return parts.isEmpty ? nil : parts.joined(separator: " ")
  }

  private var hiddenNote: String? {
    let mainHidden = model.hiddenLanes.contains(.main)
    let rowsHidden = !model.hiddenRows.isEmpty || !model.hiddenLanes.subtracting([.main]).isEmpty
    return Self.hiddenTracksNote(rowsHidden: rowsHidden, mainHidden: mainHidden)
  }

  var body: some View {
    VStack(spacing: 0) {
      // Top header bar (44pt, #303030)
      HStack {
        Text("Export")
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(MacTheme.textPrimary)
        Spacer()
        Button { isPresented = false } label: {
          Image(systemName: "xmark")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 24, height: 24)
            .background(MacTheme.controlBg, in: Circle())
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 16)
      .frame(height: 44)
      .background(MacTheme.headerBg)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      // Two-column body: Cover Preview (left) | Export Settings (right)
      HStack(spacing: 0) {
        // Left column: Cover thumbnail + project metadata + editable title (scrollable so stacked warnings never clip)
        ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 12) {
          ZStack(alignment: .bottom) {
            Group {
              if let cover = model.coverPicture {
                Image(uiImage: cover).resizable().scaledToFill()
              } else if let first = model.cut.pieces.first, let frame = model.filmstrip.frame(first.clip, at: first.firstShown) {
                Image(uiImage: frame).resizable().scaledToFill()
              } else {
                Rectangle().fill(MacTheme.windowBg)
                  .overlay {
                    Image(systemName: "film").font(.system(size: 28)).foregroundStyle(MacTheme.textMuted)
                  }
              }
            }
            .frame(
              width: 212,
              height: activeRange != nil
                ? 156
                : (Self.trailingAudioWarning(pictureEnd: model.cut.pictureEnd, trailingAudioSeconds: model.cut.trailingAudioSeconds, hasActiveRange: false) != nil
                   ? (inOutRange == nil ? 188 : 156)
                   : (inOutRange == nil ? 242 : 196))
            )
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))

            HStack(spacing: 6) {
              Button {
                commitTitleIfNeeded()          // (the dialog closes for the save panel: a title typed here names the file)
                onExportCoverPNG()
              } label: {
                Label("Save PNG", systemImage: "square.and.arrow.down")
                  .font(.system(size: 10, weight: .medium))
                  .foregroundStyle(.white)
                  .padding(.horizontal, 7).padding(.vertical, 4)
                  .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 5))
              }
              .buttonStyle(.plain)
              .help("Export cover image as a PNG file")

              Spacer(minLength: 4)

              Button {
                isPresented = false
                onOpenCover()
              } label: {
                Label("Edit cover", systemImage: "pencil")
                  .font(.system(size: 10, weight: .medium))
                  .foregroundStyle(.white)
                  .padding(.horizontal, 7).padding(.vertical, 4)
                  .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 5))
              }
              .buttonStyle(.plain)
            }
            .padding(8)
          }

          VStack(alignment: .leading, spacing: 5) {
            Text("Title")
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(MacTheme.textMuted)
            TextField("Project title", text: $draftTitle)
              .textFieldStyle(.plain)
              .font(.system(size: 12))
              .foregroundStyle(MacTheme.textPrimary)
              .tint(MacTheme.accent)
              .padding(.horizontal, 9).frame(height: 28)
              .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 5))
              .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
              .onSubmit { _ = model.store.rename(draftTitle) }
          }

          if let r = inOutRange, model.store.exportKind == .video {
            VStack(alignment: .leading, spacing: 5) {
              HStack(spacing: 6) {
                Text("Range")
                  .font(.system(size: 11, weight: .medium))
                  .foregroundStyle(MacTheme.textMuted)
                Spacer(minLength: 4)
                Text("\(TimelineEditor.clock(r.lo)) – \(TimelineEditor.clock(r.hi))")
                  .font(.system(size: 10, weight: .medium).monospacedDigit())
                  .foregroundStyle(exportRangeOnly ? MacTheme.accentText : MacTheme.textMuted)
                if onClearInOut != nil {
                  Button {
                    exportRangeOnly = false
                    onClearInOut?()
                  } label: {
                    Text("Clear")
                      .font(.system(size: 10, weight: .semibold))
                      .foregroundStyle(MacTheme.textSecondary)
                      .padding(.horizontal, 5).padding(.vertical, 2)
                      .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
                  }
                  .buttonStyle(.plain)
                  .help("Clear timeline In/Out marks (⌥X)")
                  .accessibilityIdentifier("export.range.clear")
                }
              }
              let rangeLocked = macDestination == .share
              HStack(spacing: 4) {
                rangePill("Full Timeline", active: rangeLocked || !exportRangeOnly) { exportRangeOnly = false }
                rangePill("Selected Range", active: !rangeLocked && exportRangeOnly) { exportRangeOnly = true }
              }
              .disabled(rangeLocked)
              .opacity(rangeLocked ? 0.45 : 1)
              if let warning = Self.rangeExportWarning(range: activeRange, fullDuration: max(model.cut.duration, model.cut.videoLength)) {
                HStack(alignment: .top, spacing: 5) {
                  Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Color(red: 0.96, green: 0.68, blue: 0.24))
                    .padding(.top, 1)
                  Text(warning)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color(red: 0.96, green: 0.68, blue: 0.24))
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)
              }
            }
          }

          if model.store.exportKind == .video {
            VStack(alignment: .leading, spacing: 5) {
              Text("Destination")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(MacTheme.textMuted)
              HStack(spacing: 4) {
                ForEach(MacExportDestination.allCases) { dest in
                  rangePill(dest.title, active: macDestination == dest) {
                    macDestinationRaw = dest.rawValue
                    if dest == .share { exportRangeOnly = false }
                  }
                  .accessibilityIdentifier("export.destination.\(dest.rawValue)")
                }
              }
              if macDestination == .share && inOutRange != nil {
                Text("Save & Share exports the full timeline and opens the share page.")
                  .font(.system(size: 10))
                  .foregroundStyle(MacTheme.textMuted)
                  .fixedSize(horizontal: false, vertical: true)
              }
            }
          }

          HStack(spacing: 6) {
            metaPill(TimelineEditor.clock(exportDuration))
            metaPill("\(currentExport.width)×\(currentExport.height)")
            metaPill("\(currentExport.fps)fps")
          }

          Button { exportCompleteSound.toggle() } label: {
            HStack(spacing: 6) {
              Image(systemName: exportCompleteSound ? "checkmark.square.fill" : "square")
                .font(.system(size: 12.5))
                .foregroundStyle(exportCompleteSound ? MacTheme.accentText : MacTheme.textMuted)
              Text("Chime when done")
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.textSecondary)
            }
          }
          .buttonStyle(.plain)

          if model.store.exportKind == .video,
             let tailWarn = Self.trailingAudioWarning(pictureEnd: model.cut.pictureEnd, trailingAudioSeconds: model.cut.trailingAudioSeconds, hasActiveRange: activeRange != nil) {
            VStack(alignment: .leading, spacing: 5) {
              HStack(alignment: .top, spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                  .font(.system(size: 10))
                  .foregroundStyle(Color(red: 0.96, green: 0.68, blue: 0.24))
                  .padding(.top, 1)
                Text(tailWarn)
                  .font(.system(size: 10, weight: .medium))
                  .foregroundStyle(Color(red: 0.96, green: 0.68, blue: 0.24))
                  .fixedSize(horizontal: false, vertical: true)
              }
              if let onTrimTrailingAudio {
                Button {
                  onTrimTrailingAudio()
                } label: {
                  Text("Trim Audio to Video")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(MacTheme.textPrimary)
                    .padding(.horizontal, 8).padding(.vertical, 3.5)
                    .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(red: 0.96, green: 0.68, blue: 0.24).opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("Trim audio tracks extending past the last video clip (⌘Z to undo)")
                .accessibilityIdentifier("export.trimTrailingAudio")
              }
            }
          }

          if model.store.exportKind == .video, let note = hiddenNote {
            Text(note)
              .font(.system(size: 10))
              .foregroundStyle(MacTheme.textMuted)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .padding(18)
        }
        .frame(width: 248)
        .background(MacTheme.panelBg)

        Rectangle().fill(MacTheme.hairline).frame(width: 1)

        // Right column: ExportSettingsPanel + Desktop Bitrate Presets, Codec & Companion Exports
        VStack(spacing: 0) {
          ExportSettingsPanel(
            store: model.store,
            seconds: exportDuration,
            format: model.format,
            showsHDRFootage: model.showsHDRFootage,
            superResolutionCost: model.superResolutionCost,
            embeddedInDesktopDialog: true,
            changed: onChanged
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(MacTheme.panelBg)

          Rectangle().fill(MacTheme.hairline).frame(height: 1)

          desktopExportExtras
        }
      }

      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      // Bottom Footer (48pt, #303030)
      HStack(spacing: 10) {
        Text(model.store.exportKind == .video ? "MP4 · \(codecLabel) · \(rateControlLabel) · \(colorSpaceLabel)" : model.store.exportKind == .gif ? "Animated GIF" : "Audio Only · M4A")
          .font(.system(size: 11))
          .foregroundStyle(MacTheme.textMuted)
          .lineLimit(1)
        Spacer()
        Button { isPresented = false } label: {
          Text("Cancel")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(MacTheme.textPrimary)
            .padding(.horizontal, 16).frame(height: 30)
            .background(MacTheme.buttonBg, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)

        Button {
          commitDraftFieldsIfNeeded()
          isPresented = false
          if model.store.exportKind == .video {
            switch macDestination {
            case .files: onExportToFinder(activeRange)
            case .photos: onExportToPhotos(activeRange)
            case .share: onExport()
            }
          } else {
            onExport()
          }
        } label: {
          HStack(spacing: 5) {
            Image(systemName: primaryButtonSymbol)
              .font(.system(size: 11.5, weight: .semibold))
            Text(primaryButtonTitle)
              .font(.system(size: 12, weight: .semibold))
          }
          .foregroundStyle(MacTheme.accentForeground)
          .padding(.horizontal, 18).frame(height: 30)
          .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(saving || exportingToFolder || estimating || model.nothingToSave)
        .opacity(saving || exportingToFolder || estimating || model.nothingToSave ? 0.5 : 1)
        .help(primaryButtonHelp)
      }
      .padding(.horizontal, 16)
      .frame(height: 48)
      .background(MacTheme.headerBg)
    }
    .frame(
      minWidth: 660,
      idealWidth: 780,
      maxWidth: 940,
      minHeight: 540,
      idealHeight: 620,
      maxHeight: 740
    )
    .background(MacTheme.panelBg)
    .macControls()
    .modifier(DesktopExportSheetSizing())
    .background {
      Button("Close") { isPresented = false }
        .keyboardShortcut(.cancelAction)
        .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
    .onAppear {
      draftTitle = model.store.title
      exportRangeOnly = (macDestination == .share)
        ? false
        : Self.defaultExportRangeOnly(hasInOut: inOutRange != nil)
      syncBitratePresetFromSettings()
      rateControlRaw = model.store.settings.savesConstantBitrate
        ? DesktopBitrateRateControl.cbr.rawValue
        : DesktopBitrateRateControl.vbr.rawValue
    }
    .onChange(of: inOutRange == nil) { _, gone in
      if gone { exportRangeOnly = false }
    }
    .onChange(of: model.store.settings.exportMbps) { _, _ in
      syncBitratePresetFromSettings()
    }
    // (a new resolution moves the recommendation, so the same stored bitrate can be another preset: shown again, and
    // the Kbps field with it. The stored bitrate itself is left as it was chosen.)
    .onChange(of: currentExport.recommendedMbps) { _, _ in
      syncBitratePresetFromSettings()
    }
    .onChange(of: model.store.settings.exportConstantBitrate) { _, cbr in
      rateControlRaw = (cbr == true ? DesktopBitrateRateControl.cbr : .vbr).rawValue
    }
    .task(id: Int(model.cut.videoLength * 10)) { hdrFootage = await model.showsHDRFootage() }
  }

  private var desktopExportExtras: some View {
    VStack(alignment: .leading, spacing: 9) {
      if model.store.exportKind == .video {
        // Bitrate preset & Custom Kbps + VBR/CBR controls
        HStack(spacing: 8) {
          Text("Bit rate")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(MacTheme.textMuted)
            .frame(width: 68, alignment: .leading)

          HStack(spacing: 4) {
            ForEach(DesktopBitratePreset.allCases) { preset in
              let active = bitratePreset == preset
              Button {
                applyBitratePreset(preset)
              } label: {
                Text(preset.title)
                  .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                  .foregroundStyle(active ? MacTheme.accentForeground : MacTheme.textSecondary)
                  .padding(.horizontal, 8).frame(height: 24)
                  .background(active ? MacTheme.accent : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
              }
              .buttonStyle(.plain)
            }
          }
          Spacer(minLength: 4)
          HStack(spacing: 3) {
            ForEach(DesktopBitrateRateControl.allCases) { rc in
              let on = (rc == .cbr) == model.store.settings.savesConstantBitrate
              Button { applyRateControl(rc) } label: {
                Text(rc.rawValue)
                  .font(.system(size: 10, weight: on ? .semibold : .medium))
                  .foregroundStyle(on ? MacTheme.accentForeground : MacTheme.textSecondary)
                  .padding(.horizontal, 8).frame(height: 22)
                  .background(on ? MacTheme.accent : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
              }
              .buttonStyle(.plain)
              .accessibilityIdentifier("export.rateControl.\(rc.rawValue.lowercased())")
            }
          }
        }

        if bitratePreset == .customized {
          HStack(spacing: 8) {
            Color.clear.frame(width: 68, height: 1)
            HStack(spacing: 4) {
              TextField("16000", text: $customKbpsText)
                .textFieldStyle(.plain)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(MacTheme.textPrimary)
                .frame(width: 64)
                .padding(.horizontal, 7).frame(height: 24)
                .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                .onSubmit { applyCustomKbps() }
              Text("Kbps")
                .font(.system(size: 10.5))
                .foregroundStyle(MacTheme.textMuted)
              Button("Apply") { applyCustomKbps() }
                .buttonStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(MacTheme.accentText)
                .padding(.horizontal, 6)
            }
            Spacer(minLength: 0)
          }
        }

        // Codec, Container & Color space specs row
        HStack(spacing: 8) {
          Text("Encoding")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(MacTheme.textMuted)
            .frame(width: 68, alignment: .leading)
          metaPill("Codec: \(codecLabel)")
          metaPill("Format: MP4")
          metaPill(colorSpaceLabel)
          Spacer(minLength: 0)
        }
      }

      // Companion outputs: standalone audio & captions (.SRT / .TXT)
      HStack(spacing: 8) {
        Text("Companion")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(MacTheme.textMuted)
          .frame(width: 68, alignment: .leading)

        if model.store.exportKind != .sound {
          Button {
            commitTitleIfNeeded()
            onExportAudio()
          } label: {
            HStack(spacing: 4) {
              Image(systemName: "waveform").font(.system(size: 10))
              Text("Export Audio (.m4a)")
                .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(MacTheme.textPrimary)
            .padding(.horizontal, 9).frame(height: 24)
            .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
          }
          .buttonStyle(.plain)
          .disabled(saving || exportingToFolder || model.nothingToSave)
          .opacity((saving || exportingToFolder || model.nothingToSave) ? 0.5 : 1)
        }

        HStack(spacing: 0) {
          ForEach(DesktopCaptionExportFormat.allCases) { fmt in
            let on = captionFormat == fmt
            Button { captionFormat = fmt } label: {
              Text(fmt.rawValue)
                .font(.system(size: 9.5, weight: on ? .semibold : .medium))
                .foregroundStyle(on ? MacTheme.accentForeground : MacTheme.textSecondary)
                .padding(.horizontal, 6).frame(height: 24)
                .background(on ? MacTheme.accent : MacTheme.windowBg)
            }
            .buttonStyle(.plain)
          }
          Button {
            commitTitleIfNeeded()
            onExportCaptions(captionFormat)
          } label: {
            HStack(spacing: 4) {
              Image(systemName: "captions.bubble").font(.system(size: 10))
              Text("Export Captions")
                .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(model.hasAnyCaptions ? MacTheme.textPrimary : MacTheme.textMuted)
            .padding(.horizontal, 8).frame(height: 24)
            .background(MacTheme.controlBg)
          }
          .buttonStyle(.plain)
          .disabled(!model.hasAnyCaptions)
        }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        .opacity(model.hasAnyCaptions ? 1 : 0.5)

        Spacer(minLength: 0)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 11)
    .background(MacTheme.headerBg.opacity(0.6))
  }

  private func syncBitratePresetFromSettings() {
    let rec = currentExport.recommendedMbps
    bitratePreset = DesktopBitratePreset.preset(for: model.store.settings.exportMbps, recommendedMbps: rec)
    let activeMbps = model.store.settings.exportMbps ?? Int(rec.rounded())
    customKbpsText = "\(activeMbps * 1000)"
  }

  private func applyBitratePreset(_ preset: DesktopBitratePreset) {
    bitratePreset = preset
    let rec = currentExport.recommendedMbps
    let parsedKbps = Int(customKbpsText.trimmingCharacters(in: .whitespaces)) ?? (currentExport.mbps * 1000)
    var s = model.store.settings
    if let mbps = DesktopBitratePreset.mbps(for: preset, recommendedMbps: rec, customKbps: parsedKbps) {
      s.pickExportMbps(mbps)
      customKbpsText = "\(mbps * 1000)"
    } else {
      s.followRecommendedBitrate()
      customKbpsText = "\(Int(rec.rounded()) * 1000)"
    }
    if s != model.store.settings {
      model.store.settings = s
      model.store.saveMeta()
      onChanged()
    }
  }

  private func applyCustomKbps() {
    let parsed = Int(customKbpsText.trimmingCharacters(in: .whitespaces)) ?? (currentExport.mbps * 1000)
    guard let mbps = DesktopBitratePreset.mbps(for: .customized, recommendedMbps: currentExport.recommendedMbps, customKbps: parsed) else { return }
    customKbpsText = "\(mbps * 1000)"
    bitratePreset = .customized
    var s = model.store.settings
    s.pickExportMbps(mbps)
    if s != model.store.settings {
      model.store.settings = s
      model.store.saveMeta()
      onChanged()
    }
  }

  private func applyRateControl(_ rc: DesktopBitrateRateControl) {
    rateControlRaw = rc.rawValue
    var s = model.store.settings
    s.setExportConstantBitrate(rc == .cbr)
    if s != model.store.settings {
      model.store.settings = s
      model.store.saveMeta()
      onChanged()
    }
  }

  nonisolated static func primaryButtonLabel(kind: ProjectStore.ExportKind, hasActiveRange: Bool, busy: Bool) -> String {
    if busy { return "Exporting…" }
    if kind == .video { return hasActiveRange ? "Export Range…" : "Export…" }
    return "Export"
  }

  private var primaryButtonSymbol: String {
    guard model.store.exportKind == .video else { return "square.and.arrow.up" }
    switch macDestination {
    case .files: return "square.and.arrow.up"
    case .photos: return "photo.on.rectangle"
    case .share: return "paperplane.fill"
    }
  }

  private var primaryButtonHelp: String {
    guard model.store.exportKind == .video else { return "Export" }
    switch macDestination {
    case .files:
      return activeRange != nil
        ? "Save your project edit and export the selected range as an MP4 to Files"
        : "Save your project edit and export an MP4 to Files"
    case .photos:
      return activeRange != nil
        ? "Save your project edit and export the selected range as an MP4 to Photos"
        : "Save your project edit and export an MP4 to Photos"
    case .share:
      return "Save your project edit and open the share page"
    }
  }

  private var primaryButtonTitle: String {
    if model.store.exportKind == .video && !(saving || exportingToFolder) {
      switch macDestination {
      case .files:
        return activeRange != nil ? "Export Range…" : "Export…"
      case .photos:
        return activeRange != nil ? "Save Range to Photos" : "Save to Photos"
      case .share:
        return "Save & Share"
      }
    }
    return Self.primaryButtonLabel(kind: model.store.exportKind, hasActiveRange: activeRange != nil, busy: saving || exportingToFolder)
  }

  private func commitTitleIfNeeded() {
    let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty && trimmed != model.store.title {
      _ = model.store.rename(trimmed)
    }
  }

  private func commitDraftFieldsIfNeeded() {
    commitTitleIfNeeded()
    if bitratePreset == .customized {
      applyCustomKbps()
    }
  }

  private func rangePill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: 10.5, weight: active ? .semibold : .medium))
        .foregroundStyle(active ? MacTheme.accentForeground : MacTheme.textSecondary)
        .frame(maxWidth: .infinity).frame(height: 24)
        .background(active ? MacTheme.accent : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
    }
    .buttonStyle(.plain)
  }

  private func metaPill(_ text: String) -> some View {
    Text(text)
      .font(.system(size: 10, weight: .medium).monospacedDigit())
      .foregroundStyle(MacTheme.textSecondary)
      .padding(.horizontal, 6).padding(.vertical, 3)
      .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 4))
  }
}

private struct DesktopExportSheetSizing: ViewModifier {
  func body(content: Content) -> some View {
    content.presentationSizing(.fitted)
  }
}

// MARK: - Save MP4… / Export Range… progress

/// What sits over the editor while Save MP4… or Export Range… renders (the Export dialog has closed by then): how far
/// the file is, and a Cancel that stops it.
struct MacDesktopExportProgressChip: View {
  let onCancel: () -> Void
  /// Cancel was pressed: the render stops at its next frame, which can take a moment.
  @State private var cancelling = false

  /// The readout: "Preparing…" until the first frame is written (fonts and stills come first), then the share done,
  /// never 100% before it is.
  nonisolated static func label(progress: Double?, cancelling: Bool = false) -> String {
    if cancelling { return "Cancelling…" }
    guard let progress, progress.isFinite else { return "Preparing…" }
    let done = min(1, max(0, progress))
    return "Rendering MP4  \(Int(done * 100))%"
  }

  var body: some View {
    // (read here, not handed in: each step of the render then draws this chip again, not the whole editor under it.
    // This export's own progress: while it waits behind another render it says Preparing…, not that render's percent)
    let progress: Double? = Exporter.shared.rangeProgress
    let done: Double? = progress.map { min(1, max(0, $0)) }
    HStack(spacing: 10) {
      if done == nil || cancelling {
        ProgressView().controlSize(.small)
      }
      VStack(alignment: .leading, spacing: 4) {
        Text(Self.label(progress: progress, cancelling: cancelling))
          .font(.system(size: 12, weight: .medium).monospacedDigit())
          .foregroundStyle(MacTheme.textPrimary)
        if let done, !cancelling {
          ZStack(alignment: .leading) {
            Capsule().fill(MacTheme.controlBg).frame(width: 150, height: 3)
            Capsule().fill(MacTheme.accent).frame(width: 150 * CGFloat(done), height: 3)
          }
        }
      }
      Button {
        cancelling = true
        onCancel()
      } label: {
        Text("Cancel")
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(MacTheme.textPrimary)
          .padding(.horizontal, 11).frame(height: 24)
          .background(MacTheme.buttonBg, in: RoundedRectangle(cornerRadius: 5))
      }
      .buttonStyle(.plain)
      .disabled(cancelling)
      .opacity(cancelling ? 0.5 : 1)
      .help("Stop rendering this MP4")
      .accessibilityIdentifier("export.progress.cancel")
    }
    .padding(.horizontal, 14).padding(.vertical, 9)
    .background(MacTheme.headerBg, in: Capsule())
    .overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
    .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
    .accessibilityIdentifier("export.progress")
  }
}


struct MacShortcutsSheet: View {
  @Binding var isPresented: Bool
  @Environment(\.openWindow) private var openWindow
  @State private var searchQuery = ""
  private var keybinds: MacKeybindsStore { .shared }

  struct GroupItem: Identifiable {
    let id = UUID()
    let title: String
    let rows: [(String, String)]
  }

  /// (static and not private: a test checks every Timeline command's key is listed here)
  static let groups: [GroupItem] = [
    GroupItem(title: "Playback & Shuttle", rows: [
      ("Play / Pause", "Space"),
      ("Play In to Out", "/"),
      ("Shuttle Reverse (-1×/-2×/-4×)", "J"),
      ("Shuttle Stop", "K"),
      ("Shuttle Forward (1×/2×/4×)", "L"),
      ("Previous / Next Frame", "← / →"),
      ("Jump 1 Second", "⇧← / ⇧→"),
      ("Previous / Next Cut", "↑ / ↓"),
      ("Go to Start / End", "Home / End"),
      ("Add / Remove Marker", "M"),
      ("Prev / Next Marker", "⌥[ / ⌥]"),
    ]),
    GroupItem(title: "Timeline Editing", rows: [
      ("Select Mode", "A"),
      ("Split / Blade Mode", "B"),
      ("Select Leftward", "["),
      ("Select Rightward", "]"),
      ("Mark In / Mark Out", "I / O"),
      ("Clear In & Out", "⌥X"),
      ("Ripple Delete Range", "⇧⌫"),
      ("Split at Playhead", "⌘B"),
      ("Split All Tracks", "⇧⌘B"),
      ("Delete Left of Playhead", "Q"),
      ("Delete Right of Playhead", "W"),
      ("Freeze Frame", "⇧F"),
      ("Duplicate Selected", "⌘D"),
      ("Duplicate While Dragging", "⌥ + Drag"),
      ("Multi-Select Clips", "⌘ / ⇧ + Click"),
      ("Select All", "⌘A"),
      ("Nudge Selected on Canvas", "⌥ + Arrows"),
      ("Nudge on Canvas 10 px", "⇧⌥ + Arrows"),
      ("Delete Selected", "⌫"),
      ("Mute / Unmute Clip", "⇧M"),
      ("Deactivate / Activate Clip", "V"),
      ("Cut / Copy / Paste", "⌘X / ⌘C / ⌘V"),
      ("Copy / Paste Attributes", "⇧⌘C / ⇧⌘V"),
      ("Group / Ungroup Clips", "⌘G / ⇧⌘G"),
      ("Create Compound Clip", "⌥G"),
      ("Ungroup Compound Clip", "⇧⌥G"),
      ("Undo / Redo", "⌘Z / ⇧⌘Z"),
    ]),
    GroupItem(title: "View, Zoom & Export", rows: [
      ("Toggle Auto Snapping", "N"),
      ("Toggle Preview Axis (Skim)", "S"),
      ("Toggle Video Scopes", "⌥W"),
      ("Zoom In / Out", "⌘= / ⌘-"),
      ("Zoom to Fit Timeline", "⇧Z"),
      ("Cursor-Anchored Zoom", "⌘ + Scroll"),
      ("Keyframe Curves", "⌥K"),
      ("AI Edit", "⌘I"),
      ("Quick Finder", "⌘K"),
      ("Ask AI Edit / New Chat", "⌘L / ⇧⌘L"),
      ("Import Media", "⌘O"),
      ("Explore", "⇧⌘E"),
      ("Toggle Sidebar", "⌥⌘S"),
      ("Toggle Browser / Inspector", "⌥⌘1 / ⌥⌘3"),
      ("Vertical 50/50 Split", "⌥⌘2"),
      ("Full Screen Preview", "⇧⌘F"),
      ("Export Dialog", "⌘E"),
      ("Save Project Draft", "⌘S"),
      ("Settings", "⌘,"),
      ("Show Shortcuts", "⌘/"),
    ]),
  ]

  /// Live groups reflecting active `MacKeybindsStore` preset & custom bindings (falls back to `Self.groups` for mouse/window rows).
  private var liveGroups: [GroupItem] {
    Self.liveGroups(for: keybinds, query: searchQuery)
  }

  @MainActor
  static func liveGroups(for k: MacKeybindsStore = .shared, query: String = "") -> [GroupItem] {
    let all: [GroupItem] = [
      GroupItem(title: "Playback & Shuttle", rows: [
        ("Play / Pause", k.label(for: .playPause)),
        ("Play In to Out", k.label(for: .playInToOut)),
        ("Shuttle Reverse (-1×/-2×/-4×)", k.label(for: .shuttleReverse)),
        ("Shuttle Stop", k.label(for: .shuttleStop)),
        ("Shuttle Forward (1×/2×/4×)", k.label(for: .shuttleForward)),
        ("Previous / Next Frame", "\(k.label(for: .previousFrame)) / \(k.label(for: .nextFrame))"),
        ("Jump 1 Second", "\(k.label(for: .backSecond)) / \(k.label(for: .forwardSecond))"),
        ("Previous / Next Cut", "\(k.label(for: .previousCut)) / \(k.label(for: .nextCut))"),
        ("Go to Start / End", "\(k.label(for: .goToStart)) / \(k.label(for: .goToEnd))"),
        ("Add / Remove Marker", k.label(for: .toggleMarker)),
        ("Prev / Next Marker", "\(k.label(for: .previousMarker)) / \(k.label(for: .nextMarker))"),
      ]),
      GroupItem(title: "Timeline Editing", rows: [
        ("Select Mode", k.label(for: .selectTool)),
        ("Split / Blade Mode", k.label(for: .bladeTool)),
        ("Select Leftward", k.label(for: .selectLeftwardTool)),
        ("Select Rightward", k.label(for: .selectRightwardTool)),
        ("Mark In / Mark Out", "\(k.label(for: .markIn)) / \(k.label(for: .markOut))"),
        ("Clear In & Out", k.label(for: .clearInOut)),
        ("Ripple Delete Range", k.label(for: .rippleDeleteRange)),
        ("Split at Playhead", k.label(for: .split)),
        ("Split All Tracks", k.label(for: .splitAll)),
        ("Delete Left of Playhead", k.label(for: .deleteBefore)),
        ("Delete Right of Playhead", k.label(for: .deleteAfter)),
        ("Freeze Frame", k.label(for: .freezeFrame)),
        ("Duplicate Selected", k.label(for: .duplicate)),
        ("Duplicate While Dragging", "⌥ + Drag"),
        ("Multi-Select Clips", "⌘ / ⇧ + Click"),
        ("Select All", k.label(for: .selectAll)),
        ("Nudge Selected on Canvas", "⌥ + Arrows"),
        ("Nudge on Canvas 10 px", "⇧⌥ + Arrows"),
        ("Delete Selected", k.label(for: .deleteSelection)),
        ("Mute / Unmute Clip", k.label(for: .toggleMute)),
        ("Deactivate / Activate Clip", k.label(for: .toggleDeactivateClip)),
        ("Cut / Copy / Paste", "\(k.label(for: .cut)) / \(k.label(for: .copy)) / \(k.label(for: .paste))"),
        ("Copy / Paste Attributes", "\(k.label(for: .copyAttributes)) / \(k.label(for: .pasteAttributes))"),
        ("Group / Ungroup Clips", "\(k.label(for: .groupClips)) / \(k.label(for: .ungroupClips))"),
        ("Create Compound Clip", k.label(for: .createCompoundClip)),
        ("Ungroup Compound Clip", k.label(for: .ungroupCompoundClip)),
        ("Undo / Redo", "\(k.label(for: .undo)) / \(k.label(for: .redo))"),
      ]),
      GroupItem(title: "View, Zoom & Export", rows: [
        ("Toggle Auto Snapping", k.label(for: .toggleSnapping)),
        ("Toggle Preview Axis (Skim)", k.label(for: .toggleSkim)),
        ("Toggle Video Scopes", k.label(for: .toggleScopes)),
        ("Zoom In / Out", "\(k.label(for: .zoomIn)) / \(k.label(for: .zoomOut))"),
        ("Zoom to Fit Timeline", k.label(for: .zoomToFit)),
        ("Cursor-Anchored Zoom", "⌘ + Scroll"),
        ("Keyframe Curves", k.label(for: .openKeyframeGraphs)),
        ("AI Edit", k.label(for: .toggleAIChat)),
        ("Quick Finder", "⌘K"),
        ("Ask AI Edit / New Chat", "\(k.label(for: .askEditPilot)) / \(k.label(for: .newEditPilotChat))"),
        ("Import Media", k.label(for: .importMedia)),
        ("Explore", "⇧⌘E"),
        ("Toggle Sidebar", "⌥⌘S"),
        ("Toggle Browser / Inspector", "⌥⌘1 / ⌥⌘3"),
        ("Vertical 50/50 Split", "⌥⌘2"),
        ("Full Screen Preview", k.label(for: .fullScreen)),
        ("Export Dialog", k.label(for: .openExportDialog)),
        ("Save Project Draft", "⌘S"),
        ("Settings", "⌘,"),
        ("Show Shortcuts", k.label(for: .showShortcuts)),
      ]),
    ]
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !q.isEmpty else { return all }
    return all.compactMap { g in
      let rows = g.rows.filter { $0.0.lowercased().contains(q) || $0.1.lowercased().contains(q) }
      return rows.isEmpty ? nil : GroupItem(title: g.title, rows: rows)
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        HStack(spacing: 7) {
          Image(systemName: "keyboard").font(.system(size: 13)).foregroundStyle(MacTheme.accentText)
          Text("Keyboard Shortcuts")
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
          if keybinds.hasAnyCustomizations() {
            Text("Custom")
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(MacTheme.accentText)
              .padding(.horizontal, 7).padding(.vertical, 2)
              .background(MacTheme.accent.opacity(0.14), in: Capsule())
          }
        }

        Spacer()

        HStack(spacing: 5) {
          Image(systemName: "magnifyingglass").font(.system(size: 10.5)).foregroundStyle(MacTheme.textMuted)
          TextField("Filter…", text: $searchQuery)
            .textFieldStyle(.plain)
            .font(.system(size: 11.5))
            .foregroundStyle(MacTheme.textPrimary)
            .frame(width: 130)
          if !searchQuery.isEmpty {
            Button { searchQuery = "" } label: {
              Image(systemName: "xmark.circle.fill").font(.system(size: 10.5)).foregroundStyle(MacTheme.textMuted)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 8).frame(height: 24)
        .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))

        Button {
          isPresented = false
          MacSettingsWindow.Router.shared.request(.shortcuts)
          if !MacSettingsWindow.focusExistingIfOpen() {
            openWindow(id: MacSettingsWindow.id)
          }
        } label: {
          Label("Customize…", systemImage: "slider.horizontal.3")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MacTheme.accentForeground)
            .padding(.horizontal, 9).frame(height: 24)
            .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)

        Button { isPresented = false } label: {
          Image(systemName: "xmark")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 24, height: 24)
            .background(MacTheme.controlBg, in: Circle())
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 16)
      .frame(height: 44)
      .background(MacTheme.headerBg)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      ScrollView(.vertical) {
        HStack(alignment: .top, spacing: 14) {
          ForEach(liveGroups) { g in
            VStack(alignment: .leading, spacing: 8) {
              Text(g.title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(MacTheme.accentText)
                .padding(.bottom, 2)
              ForEach(g.rows, id: \.0) { label, key in
                HStack(spacing: 6) {
                  Text(label)
                    .font(.system(size: 11))
                    .foregroundStyle(MacTheme.textSecondary)
                    .lineLimit(1)
                  Spacer(minLength: 4)
                  Text(key)
                    .font(.system(size: 10, weight: .semibold).monospaced())
                    .foregroundStyle(MacTheme.textPrimary)
                    .padding(.horizontal, 6).padding(.vertical, 2.5)
                    .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(MacTheme.hairline, lineWidth: 1))
                }
              }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
          }
        }
        .padding(16)
      }
    }
    .frame(
      minWidth: 740,
      idealWidth: 740,
      maxWidth: 740,
      minHeight: 420,
      idealHeight: 420
    )
    .background(MacTheme.panelBg)
    .macControls()
    .modifier(MacShortcutsSizing())
    .background {
      Button("Close") { isPresented = false }
        .keyboardShortcut(.cancelAction)
        .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
  }
}

private struct MacShortcutsSizing: ViewModifier {
  func body(content: Content) -> some View {
    content.presentationSizing(.fitted)
  }
}

// MARK: - Plotted Speed Curve Thumbnail (Speed › Curve Presets)

struct MacCurveThumb: View {
  let title: String
  let points: [[Double]]
  let active: Bool

  var body: some View {
    VStack(spacing: 4) {
      Canvas { ctx, size in
        let padX: CGFloat = 6, padY: CGFloat = 6
        let w = size.width - padX * 2, h = size.height - padY * 2
        // 1.0x reference midline
        var mid = Path()
        mid.move(to: CGPoint(x: padX, y: padY + h * 0.6))
        mid.addLine(to: CGPoint(x: padX + w, y: padY + h * 0.6))
        ctx.stroke(mid, with: .color(.white.opacity(0.14)), style: StrokeStyle(lineWidth: 0.75, dash: [2, 2]))

        guard !points.isEmpty else { return }
        let coords: [CGPoint] = points.compactMap { pt in
          guard pt.count >= 2 else { return nil }
          let nx = CGFloat(min(1, max(0, pt[0])))
          // Map speed 0.1...10 logarithmically into 0...1 vertically
          let spd = max(0.1, min(10.0, pt[1]))
          let ny = CGFloat((log(spd) - log(0.1)) / (log(10.0) - log(0.1)))
          return CGPoint(x: padX + nx * w, y: padY + (1 - ny) * h)
        }
        guard coords.count >= 2 else { return }
        var curve = Path()
        curve.move(to: coords[0])
        for i in 1..<coords.count {
          let prev = coords[i - 1], cur = coords[i]
          let midX = (prev.x + cur.x) / 2
          curve.addCurve(to: cur, control1: CGPoint(x: midX, y: prev.y), control2: CGPoint(x: midX, y: cur.y))
        }
        ctx.stroke(curve, with: .color(active ? MacTheme.accent : MacTheme.textSecondary), lineWidth: 1.75)

        for pt in coords {
          let dot = CGRect(x: pt.x - 2, y: pt.y - 2, width: 4, height: 4)
          ctx.fill(Path(ellipseIn: dot), with: .color(.white))
        }
      }
      .frame(height: 38)
      .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 5))
      .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(active ? MacTheme.accent : Color.white.opacity(0.06), lineWidth: active ? 1.5 : 1))

      Text(title)
        .font(.system(size: 9.5, weight: active ? .semibold : .regular))
        .foregroundStyle(active ? MacTheme.accentText : MacTheme.textSecondary)
        .lineLimit(1)
    }
  }
}

// MARK: - Visual Motion Preview Tile (Animation › In / Out / Combo)

struct MacAnimThumb: View {
  let id: String
  let title: String
  let slot: MacAnimSubTab
  let active: Bool
  var isFavorite: Bool = false
  var onToggleFavorite: (() -> Void)? = nil

  @State private var hovering = false

  private var glyph: String {
    let k = id.lowercased()
    if k.contains("fade") || k.contains("dissolve") { return "circle.lefthalf.filled" }
    if k.contains("zoom") || k.contains("grow") || k.contains("pop") || k.contains("scale") { return "arrow.up.left.and.arrow.down.right" }
    if k.contains("spin") || k.contains("rotate") || k.contains("whirl") || k.contains("pendulum") { return "arrow.clockwise" }
    if k.contains("flip") { return "rectangle.portrait.and.arrow.right" }
    if k.contains("shake") || k.contains("wobble") || k.contains("bounce") { return "waveform.path" }
    if k.contains("blur") || k.contains("flash") { return "sparkles" }
    if k.contains("left") { return "arrow.left" }
    if k.contains("right") { return "arrow.right" }
    if k.contains("up") || k.contains("rise") { return "arrow.up" }
    if k.contains("down") || k.contains("drop") { return "arrow.down" }
    switch slot {
    case .enter: return "arrow.down.left.square"
    case .exit: return "arrow.up.right.square"
    case .combo: return "sparkles.rectangle.stack"
    }
  }

  private var previewOffset: CGSize {
    guard hovering else { return .zero }
    let k = id.lowercased()
    if k.contains("left") { return CGSize(width: -4, height: 0) }
    if k.contains("right") { return CGSize(width: 4, height: 0) }
    if k.contains("up") || k.contains("rise") { return CGSize(width: 0, height: -4) }
    if k.contains("down") || k.contains("drop") { return CGSize(width: 0, height: 4) }
    return .zero
  }

  private var previewScale: CGFloat {
    guard hovering else { return 1 }
    let k = id.lowercased()
    if k.contains("zoom") || k.contains("pop") || k.contains("grow") { return 1.16 }
    if k.contains("shrink") { return 0.85 }
    return 1.04
  }

  private var previewRotation: Double {
    guard hovering else { return 0 }
    let k = id.lowercased()
    if k.contains("spin") || k.contains("rotate") || k.contains("pendulum") || k.contains("swing") { return 18 }
    return 0
  }

  var body: some View {
    VStack(spacing: 4) {
      ZStack {
        RoundedRectangle(cornerRadius: 5)
          .fill(
            LinearGradient(
              colors: [
                (active ? MacTheme.accent : Color.white).opacity(active ? 0.24 : 0.06),
                MacTheme.windowBg,
              ],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            )
          )
          .frame(height: 38)

        RoundedRectangle(cornerRadius: 3)
          .fill((active ? MacTheme.accent : MacTheme.textSecondary).opacity(0.18))
          .frame(width: 24, height: 18)
          .overlay {
            Image(systemName: glyph)
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(active ? MacTheme.accentText : MacTheme.textPrimary)
          }
          .scaleEffect(previewScale)
          .rotationEffect(.degrees(previewRotation))
          .offset(previewOffset)
          .animation(.easeInOut(duration: 0.28), value: hovering)
      }
      .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(active ? MacTheme.accent : Color.white.opacity(0.06), lineWidth: active ? 1.5 : 1))
      .overlay(alignment: .topTrailing) {
        if let onToggleFavorite, hovering || isFavorite {
          Button(action: onToggleFavorite) {
            Image(systemName: isFavorite ? "star.fill" : "star")
              .font(.system(size: 8.5, weight: .bold))
              .foregroundStyle(isFavorite ? Color(red: 0.98, green: 0.80, blue: 0.22) : .white.opacity(0.8))
              .frame(width: 16, height: 16)
              .background(Color.black.opacity(0.55), in: Circle())
          }
          .buttonStyle(.plain)
          .padding(3)
          .help(isFavorite ? "Remove from Favorites" : "Add to Favorites")
        }
      }

      Text(title)
        .font(.system(size: 9.5, weight: active ? .semibold : .regular))
        .foregroundStyle(active ? MacTheme.accentText : MacTheme.textSecondary)
        .lineLimit(1)
    }
    .onHover { hovering = $0 }
  }
}

// MARK: - 9:16 Social Safe-Zone Overlay on Player Canvas

struct MacSafeZoneOverlay: View {
  var body: some View {
    GeometryReader { geo in
      let w = geo.size.width, h = geo.size.height
      ZStack {
        // Outer safe-area dashed frame
        RoundedRectangle(cornerRadius: 2)
          .strokeBorder(MacTheme.accent.opacity(0.65), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
          .padding(.horizontal, w * 0.06)
          .padding(.top, h * 0.11)
          .padding(.bottom, h * 0.22)

        // Top bar safe margin
        VStack(spacing: 0) {
          HStack(spacing: 12) {
            Capsule().fill(.white.opacity(0.32)).frame(width: 34, height: 4)
            Capsule().fill(.white.opacity(0.55)).frame(width: 34, height: 4)
          }
          .padding(.top, h * 0.055)

          Spacer()

          // Right-side engagement icons stack + bottom caption/description safe area
          HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 5) {
              Capsule().fill(.white.opacity(0.45)).frame(width: w * 0.36, height: 6)
              Capsule().fill(.white.opacity(0.30)).frame(width: w * 0.52, height: 5)
              Capsule().fill(.white.opacity(0.24)).frame(width: w * 0.44, height: 5)
            }
            .padding(.leading, w * 0.06)
            .padding(.bottom, h * 0.06)

            Spacer()

            VStack(spacing: 10) {
              ForEach(["heart.fill", "bubble.right.fill", "bookmark.fill", "arrowshape.turn.up.right.fill"], id: \.self) { icon in
                Image(systemName: icon)
                  .font(.system(size: max(10, min(15, w * 0.055))))
                  .foregroundStyle(.white.opacity(0.45))
              }
            }
            .padding(.trailing, w * 0.045)
            .padding(.bottom, h * 0.08)
          }
        }
      }
      .frame(width: w, height: h)
    }
    .allowsHitTesting(false)
  }
}

// MARK: - Paste Attributes Selective Checklist Sheet (⇧⌘V)

struct MacPasteAttributesSheet: View {
  let sourceLabel: String
  let sourceIsPhoto: Bool
  let targetSummary: String
  @Binding var isPresented: Bool
  let onApply: (TimelineCut.AttributeGroups) -> Void

  @State private var groups: TimelineCut.AttributeGroups = .all

  private var availableGroups: TimelineCut.AttributeGroups {
    sourceIsPhoto ? [.transform, .color, .maskAndChroma, .animationAndFX] : .all
  }

  private let rows: [(TimelineCut.AttributeGroups, String, String, String)] = [
    (.transform, "Transform & Crop", "Position, scale, rotation, mirror, opacity, crop", "crop.rotate"),
    (.color, "Color & Filter", "Adjust sliders, HSL, curves, wheels, filter", "slider.horizontal.3"),
    (.audio, "Audio", "Volume gain, voice filter, change pitch", "speaker.wave.2"),
    (.speed, "Speed & Curve", "Speed rate, speed curve, smooth slow-mo", "gauge.with.dots.needle.67percent"),
    (.maskAndChroma, "Mask, Chroma & Quality", "Shape mask, chroma key, remove BG, quality", "circle.lefthalf.filled"),
    (.animationAndFX, "Animation, Blend & Clip FX", "In/Out/Combo animations, blend mode, attached FX", "sparkles"),
  ]

  var body: some View {
    let activeSelection = groups.intersection(availableGroups)
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Image(systemName: "paintbrush.pointed")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(MacTheme.accentText)
        VStack(alignment: .leading, spacing: 1) {
          Text("Paste Attributes")
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
          Text("From \(sourceLabel) → \(targetSummary)")
            .font(.system(size: 10.5))
            .foregroundStyle(MacTheme.textMuted)
            .lineLimit(1)
        }
        Spacer()
        Button { isPresented = false } label: {
          Image(systemName: "xmark")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 24, height: 24)
            .background(MacTheme.controlBg, in: Circle())
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 16)
      .frame(height: 50)
      .background(MacTheme.headerBg)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      VStack(spacing: 6) {
        HStack {
          Text("Choose attributes to apply")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(MacTheme.textSecondary)
          Spacer()
          Button(activeSelection == availableGroups ? "Clear All" : "Select All") {
            groups = activeSelection == availableGroups ? [] : availableGroups
          }
          .buttonStyle(.plain)
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(MacTheme.accentText)
        }
        .padding(.bottom, 4)

        ForEach(rows, id: \.0.rawValue) { item in
          let supported = availableGroups.contains(item.0)
          let on = supported && groups.contains(item.0)
          Button {
            guard supported else { return }
            if on { groups.remove(item.0) } else { groups.insert(item.0) }
          } label: {
            HStack(spacing: 10) {
              Image(systemName: on ? "checkmark.square.fill" : "square")
                .font(.system(size: 14))
                .foregroundStyle(on ? MacTheme.accentText : MacTheme.textMuted)
              Image(systemName: item.3)
                .font(.system(size: 12))
                .foregroundStyle(MacTheme.textSecondary)
                .frame(width: 16)
              VStack(alignment: .leading, spacing: 1) {
                Text(item.1)
                  .font(.system(size: 12, weight: .medium))
                  .foregroundStyle(MacTheme.textPrimary)
                Text(supported ? item.2 : "Not applicable when copied from a photo")
                  .font(.system(size: 10.5))
                  .foregroundStyle(MacTheme.textMuted)
              }
              Spacer()
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(on ? MacTheme.accent.opacity(0.08) : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? MacTheme.accent.opacity(0.4) : MacTheme.subtleLine, lineWidth: 1))
            .opacity(supported ? 1 : 0.45)
          }
          .buttonStyle(.plain)
          .disabled(!supported)
        }
      }
      .padding(16)
      .background(MacTheme.panelBg)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      HStack(spacing: 10) {
        Spacer()
        Button("Cancel") { isPresented = false }
          .buttonStyle(.plain)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(MacTheme.textSecondary)
          .padding(.horizontal, 14).frame(height: 30)
          .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
          .keyboardShortcut(.cancelAction)

        Button {
          onApply(activeSelection)
          isPresented = false
        } label: {
          Text("Apply")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(activeSelection.isEmpty ? MacTheme.textSecondary : MacTheme.accentForeground)
            .padding(.horizontal, 20).frame(height: 30)
            .background(activeSelection.isEmpty ? MacTheme.buttonBg : MacTheme.accent, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(activeSelection.isEmpty)
        .keyboardShortcut(.defaultAction)
      }
      .padding(.horizontal, 16)
      .frame(height: 50)
      .background(MacTheme.headerBg)
    }
    .frame(width: 400)
    .background(MacTheme.panelBg)
  }
}

// MARK: - Auto-Duck Audio Sheet (Right-Click Audio Track)

struct MacAutoDuckSheet: View {
  let trackName: String
  let hasKeyframes: Bool
  @Binding var options: TimelineCut.AutoDuckOptions
  let onApply: (TimelineCut.AutoDuckOptions) -> Void
  let onClear: () -> Void
  let onDismiss: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Image(systemName: "waveform.badge.minus")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(MacTheme.accentText)
        VStack(alignment: .leading, spacing: 1) {
          Text("Auto-Duck Audio")
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
          Text(trackName)
            .font(.system(size: 10.5))
            .foregroundStyle(MacTheme.textMuted)
            .lineLimit(1)
        }
        Spacer()
        Button(action: onDismiss) {
          Image(systemName: "xmark")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 24, height: 24)
            .background(MacTheme.controlBg, in: Circle())
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 16)
      .frame(height: 50)
      .background(MacTheme.headerBg)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      VStack(alignment: .leading, spacing: 14) {
        VStack(alignment: .leading, spacing: 6) {
          Text("Duck Under")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)
          HStack(spacing: 6) {
            ForEach(TimelineCut.DuckSpeechSource.allCases) { src in
              let active = options.source == src
              Button { options.source = src } label: {
                Text(src.title)
                  .font(.system(size: 11, weight: active ? .semibold : .medium))
                  .foregroundStyle(active ? MacTheme.accentForeground : MacTheme.textSecondary)
                  .frame(maxWidth: .infinity).frame(height: 28)
                  .background(active ? MacTheme.accent : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
              }
              .buttonStyle(.plain)
            }
          }
        }

        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text("Duck Amount")
              .font(.system(size: 11.5)).foregroundStyle(MacTheme.textSecondary)
            Spacer()
            Text(String(format: "%.0f dB", options.duckDb))
              .font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(MacTheme.textPrimary)
          }
          InspectorSlider(value: $options.duckDb, range: -30.0...(-3.0), tint: MacTheme.accent)

          HStack {
            Text("Fade Ramp")
              .font(.system(size: 11.5)).foregroundStyle(MacTheme.textSecondary)
            Spacer()
            Text(String(format: "%.2fs", options.fadeSeconds))
              .font(.system(size: 11, weight: .medium).monospacedDigit()).foregroundStyle(MacTheme.textPrimary)
          }
          InspectorSlider(value: $options.fadeSeconds, range: 0.1...1.5, tint: MacTheme.accent)
        }

        Text("Writes editable volume keyframes on this audio track so local preview and export stay 100% identical.")
          .font(.system(size: 10.5))
          .foregroundStyle(MacTheme.textMuted)
      }
      .padding(16)
      .background(MacTheme.panelBg)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      HStack(spacing: 8) {
        if hasKeyframes {
          Button {
            onClear()
            onDismiss()
          } label: {
            Text("Clear Ducking")
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(Color(red: 0.96, green: 0.42, blue: 0.42))
              .padding(.horizontal, 10).frame(height: 30)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
          }
          .buttonStyle(.plain)
        }
        Spacer()
        Button("Cancel", action: onDismiss)
          .buttonStyle(.plain)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(MacTheme.textSecondary)
          .padding(.horizontal, 14).frame(height: 30)
          .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
          .keyboardShortcut(.cancelAction)

        Button {
          onApply(options)
          onDismiss()
        } label: {
          Text("Apply Ducking")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(MacTheme.accentForeground)
            .padding(.horizontal, 18).frame(height: 30)
            .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
      }
      .padding(.horizontal, 16)
      .frame(height: 50)
      .background(MacTheme.headerBg)
    }
    .frame(width: 380)
    .background(MacTheme.panelBg)
  }
}

// MARK: - Rename Compound Clip Modal

struct MacRenameCompoundSheet: View {
  let initialName: String
  let onSave: (String) -> Void
  let onDismiss: () -> Void

  @State private var draft: String = ""
  @FocusState private var focused: Bool

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        HStack(spacing: 7) {
          Image(systemName: "square.stack.3d.up.fill")
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(Color(red: 0.62, green: 0.54, blue: 0.98))
          Text("Rename Compound Clip")
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
        }
        Spacer()
        Button(action: onDismiss) {
          Image(systemName: "xmark")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 22, height: 22)
            .background(MacTheme.controlBg, in: Circle())
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 16)
      .frame(height: 44)
      .background(MacTheme.headerBg)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      VStack(alignment: .leading, spacing: 8) {
        Text("Compound Clip Name")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(MacTheme.textMuted)
        TextField("Compound Clip", text: $draft)
          .textFieldStyle(.plain)
          .font(.system(size: 13))
          .foregroundStyle(MacTheme.textPrimary)
          .tint(MacTheme.accent)
          .focused($focused)
          .padding(.horizontal, 10).frame(height: 32)
          .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 6))
          .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(MacTheme.accent.opacity(0.65), lineWidth: 1))
          .onSubmit { commit() }
      }
      .padding(16)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      HStack(spacing: 8) {
        Spacer()
        Button("Cancel", action: onDismiss)
          .buttonStyle(.plain)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(MacTheme.textSecondary)
          .padding(.horizontal, 14).frame(height: 30)
          .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
          .keyboardShortcut(.cancelAction)
        let emptyName = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        Button(action: commit) {
          Text("Save")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(emptyName ? MacTheme.textSecondary : MacTheme.accentForeground)
            .padding(.horizontal, 18).frame(height: 30)
            .background(emptyName ? MacTheme.buttonBg : MacTheme.accent, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
        .disabled(emptyName)
      }
      .padding(.horizontal, 16)
      .frame(height: 48)
      .background(MacTheme.headerBg)
    }
    .frame(width: 340)
    .background(MacTheme.panelBg)
    .macControls()
    .presentationSizing(.fitted)
    .onAppear {
      draft = initialName
      DispatchQueue.main.async { focused = true }
    }
    .onChange(of: initialName) { _, next in
      draft = next
    }
  }

  private func commit() {
    let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    onSave(trimmed)
    onDismiss()
  }
}

// MARK: - Timeline Marker Edit Popover (Double-Click Marker on Ruler)

struct MacMarkerEditPopover: View {
  let marker: MacTimelineMarker
  let onSave: (String, String) -> Void
  let onDelete: () -> Void

  @State private var draftLabel: String = ""
  @State private var selectedHex: String = "#56BECA"
  @FocusState private var nameFocused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        HStack(spacing: 6) {
          Circle()
            .fill(MacTimelineMarker.swiftUIColor(for: selectedHex))
            .frame(width: 8, height: 8)
          Text("Edit Marker")
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
        }
        Spacer()
        Text(TimelineEditor.clock(marker.time))
          .font(.system(size: 10.5, weight: .medium).monospacedDigit())
          .foregroundStyle(MacTheme.textMuted)
          .padding(.horizontal, 6).padding(.vertical, 2)
          .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 4))
      }

      VStack(alignment: .leading, spacing: 5) {
        Text("Name")
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(MacTheme.textMuted)
        TextField("Marker note (e.g. Beat drop)", text: $draftLabel)
          .textFieldStyle(.plain)
          .font(.system(size: 12))
          .foregroundStyle(MacTheme.textPrimary)
          .tint(MacTheme.accent)
          .focused($nameFocused)
          .padding(.horizontal, 9).frame(height: 28)
          .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 5))
          .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(MacTheme.accent.opacity(0.6), lineWidth: 1))
          .onSubmit {
            onSave(draftLabel.trimmingCharacters(in: .whitespacesAndNewlines), selectedHex)
          }
      }

      VStack(alignment: .leading, spacing: 6) {
        Text("Color")
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(MacTheme.textMuted)
        HStack(spacing: 7) {
          ForEach(MacTimelineMarker.paletteHex, id: \.self) { hex in
            let picked = selectedHex.caseInsensitiveCompare(hex) == .orderedSame
            Button { selectedHex = hex } label: {
              ZStack {
                Circle()
                  .fill(MacTimelineMarker.swiftUIColor(for: hex))
                  .frame(width: 20, height: 20)
                if picked {
                  Circle()
                    .strokeBorder(.white, lineWidth: 2)
                    .frame(width: 24, height: 24)
                  Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.black.opacity(0.85))
                }
              }
              .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
          }
        }
      }

      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      HStack(spacing: 8) {
        Button(action: onDelete) {
          HStack(spacing: 4) {
            Image(systemName: "trash").font(.system(size: 10.5))
            Text("Delete").font(.system(size: 11.5, weight: .medium))
          }
          .foregroundStyle(Color(red: 0.96, green: 0.42, blue: 0.42))
          .padding(.horizontal, 9).frame(height: 26)
          .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)

        Spacer()

        Button {
          onSave(draftLabel.trimmingCharacters(in: .whitespacesAndNewlines), selectedHex)
        } label: {
          Text("Done")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(MacTheme.accentForeground)
            .padding(.horizontal, 14).frame(height: 26)
            .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
      }
    }
    .padding(14)
    .frame(width: 268)
    .background(MacTheme.panelBg)
    .onAppear {
      draftLabel = marker.label
      selectedHex = marker.colorHex
      DispatchQueue.main.async { nameFocused = true }
    }
  }
}

// MARK: - Project Settings Modal (Details › Modify)

struct MacProjectSettingsDialog: View {
  let model: TimelineEditorModel
  @Bindable var desktop: MacEditorState
  @Binding var isPresented: Bool
  let onChanged: () -> Void
  let onPickRatio: (String) -> Void

  @State private var draftTitle = ""
  @State private var selectedRatio = "Original"
  @State private var initialRatio = "Original"
  @State private var selectedQuality: ProjectStore.Quality = .standard
  @State private var initialQuality: ProjectStore.Quality = .standard
  @State private var selectedFPS: Int = 30
  @State private var initialFPS: Int = 30
  @State private var saveHDR = true
  @State private var hasHDRFootage = false
  @State private var defaultImageDur: Double = 3.0
  @State private var targetLoudness: Double = -14.0
  @State private var exportSound: Bool = false
  @State private var freeLayerEnabled: Bool = false
  @State private var proxyPreviewEnabled: Bool = false
  @State private var initialProxyPreview: Bool = false
  @State private var selectedCutoutModel: MacCutoutModel = .balanced
  @State private var initialCutoutModel: MacCutoutModel = .balanced
  @State private var cacheBytes: Int64 = 0
  @State private var cacheClearedNote = false
  @State private var cacheBusyNote = false

  private let ratioChoices = ["Original", "16:9", "9:16", "1:1", "4:3", "3:4", "2:1", "2.35:1", "1.85:1"]
  /// (480p has a button only for a project already saved at it, so it shows as what it is and Save keeps it)
  private var qualityChoices: [ProjectStore.Quality] {
    let stops: [ProjectStore.Quality] = [.draft, .standard, .q1440, .q4k]
    return initialQuality == .q480 ? [.q480] + stops : stops
  }
  private func qualitySubLabel(_ q: ProjectStore.Quality) -> String {
    switch q {
    case .q480: return "SD"
    case .draft: return "HD"
    case .standard: return "Full HD"
    case .q1440: return "QHD"
    case .q4k: return "Ultra HD"
    }
  }
  private let imageDurChoices: [Double] = [2.0, 3.0, 5.0, 8.0, 10.0]
  private let loudnessChoices: [(String, Double)] = [("Streaming -14", -14.0), ("Podcast -16", -16.0), ("Broadcast -23", -23.0)]

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Image(systemName: "slider.horizontal.3")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(MacTheme.accentText)
        Text("Modify Project Settings")
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(MacTheme.textPrimary)
        Spacer()
        Button { isPresented = false } label: {
          Image(systemName: "xmark")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 24, height: 24)
            .background(MacTheme.controlBg, in: Circle())
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 16)
      .frame(height: 46)
      .background(MacTheme.headerBg)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      ScrollView(.vertical) {
      VStack(alignment: .leading, spacing: 14) {
        // Project Name
        VStack(alignment: .leading, spacing: 5) {
          Text("Project Name")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)
          TextField("Project name", text: $draftTitle)
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .foregroundStyle(MacTheme.textPrimary)
            .tint(MacTheme.accent)
            .padding(.horizontal, 10).frame(height: 30)
            .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        }

        // Aspect Ratio
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Text("Aspect Ratio")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(MacTheme.textSecondary)
            Spacer()
            Text(model.desktopResolutionReadout)
              .font(.system(size: 10.5).monospacedDigit())
              .foregroundStyle(MacTheme.textMuted)
          }
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
            ForEach(ratioChoices, id: \.self) { ratio in
              let active = selectedRatio == ratio
              Button { selectedRatio = ratio } label: {
                Text(ratio)
                  .font(.system(size: 11, weight: active ? .semibold : .medium))
                  .foregroundStyle(active ? MacTheme.accentForeground : MacTheme.textSecondary)
                  .frame(maxWidth: .infinity).frame(height: 26)
                  .background(active ? MacTheme.accent : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
                  .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(active ? MacTheme.accent : MacTheme.subtleLine, lineWidth: 1))
              }
              .buttonStyle(.plain)
            }
          }
        }

        // Resolution
        VStack(alignment: .leading, spacing: 6) {
          Text("Resolution")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)
          HStack(spacing: 6) {
            ForEach(qualityChoices) { q in
              let active = selectedQuality == q
              Button { selectedQuality = q } label: {
                VStack(spacing: 1) {
                  Text(q.stop)
                    .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                  Text(qualitySubLabel(q))
                    .font(.system(size: 9))
                    .opacity(0.75)
                }
                .foregroundStyle(active ? MacTheme.accentForeground : MacTheme.textSecondary)
                .frame(maxWidth: .infinity).frame(height: 36)
                .background(active ? MacTheme.accent : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(active ? MacTheme.accent : MacTheme.subtleLine, lineWidth: 1))
              }
              .buttonStyle(.plain)
            }
          }
        }

        // Frame Rate
        VStack(alignment: .leading, spacing: 6) {
          Text("Frame Rate")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)
          HStack(spacing: 6) {
            ForEach(ExportSettings.frameRates, id: \.self) { rate in
              let active = selectedFPS == rate
              Button { selectedFPS = rate } label: {
                Text("\(rate) fps")
                  .font(.system(size: 11, weight: active ? .semibold : .medium).monospacedDigit())
                  .foregroundStyle(active ? MacTheme.accentForeground : MacTheme.textSecondary)
                  .frame(maxWidth: .infinity).frame(height: 28)
                  .background(active ? MacTheme.accent : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
                  .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(active ? MacTheme.accent : MacTheme.subtleLine, lineWidth: 1))
              }
              .buttonStyle(.plain)
            }
          }
        }

        // Color Space
        HStack {
          VStack(alignment: .leading, spacing: 2) {
            Text("Color Space")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(MacTheme.textSecondary)
            Text(hasHDRFootage ? (saveHDR ? "HLG / Dolby Vision HDR" : "Rec. 709 SDR") : "Rec. 709 SDR")
              .font(.system(size: 10.5))
              .foregroundStyle(MacTheme.textMuted)
          }
          Spacer()
          if hasHDRFootage {
            Toggle("HDR", isOn: $saveHDR)
              .labelsHidden()
              .tint(MacTheme.accent)
          } else {
            Text("Rec. 709")
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(MacTheme.textSecondary)
              .padding(.horizontal, 9).padding(.vertical, 4)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
          }
        }

        Rectangle().fill(MacTheme.subtleLine).frame(height: 1)

        // Editor Preferences (Image Duration, Target Loudness, Export Sound, Temp Cache)
        VStack(alignment: .leading, spacing: 10) {
          Text("Editor Preferences")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MacTheme.accentText)

          HStack {
            Text("Default Image Duration")
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(MacTheme.textSecondary)
            Spacer()
            HStack(spacing: 4) {
              ForEach(imageDurChoices, id: \.self) { sec in
                let active = abs(defaultImageDur - sec) < 0.1
                Button { defaultImageDur = sec } label: {
                  Text("\(Int(sec))s")
                    .font(.system(size: 10.5, weight: active ? .semibold : .medium).monospacedDigit())
                    .foregroundStyle(active ? MacTheme.accentForeground : MacTheme.textSecondary)
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(active ? MacTheme.accent : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
              }
            }
          }

          HStack {
            Text("Target Loudness")
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(MacTheme.textSecondary)
            Spacer()
            HStack(spacing: 4) {
              ForEach(loudnessChoices, id: \.0) { label, lufs in
                let active = abs(targetLoudness - lufs) < 0.1
                Button { targetLoudness = lufs } label: {
                  Text(label)
                    .font(.system(size: 10, weight: active ? .semibold : .medium).monospacedDigit())
                    .foregroundStyle(active ? MacTheme.accentForeground : MacTheme.textSecondary)
                    .padding(.horizontal, 7).frame(height: 24)
                    .background(active ? MacTheme.accent : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
              }
            }
          }

          VStack(alignment: .leading, spacing: 5) {
            HStack {
              Text("Background Removal Model")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(MacTheme.textSecondary)
              Spacer()
              Text(selectedCutoutModel.subtitle)
                .font(.system(size: 9.5))
                .foregroundStyle(MacTheme.textMuted)
            }
            HStack(spacing: 4) {
              ForEach([MacCutoutModel.fast, .balanced, .highQuality]) { choice in
                let active = selectedCutoutModel == choice
                Button { selectedCutoutModel = choice } label: {
                  Text(choice.rawValue)
                    .font(.system(size: 10, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? MacTheme.accentForeground : MacTheme.textSecondary)
                    .frame(maxWidth: .infinity).frame(height: 24)
                    .background(active ? MacTheme.accent : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
              }
            }
          }

          HStack {
            VStack(alignment: .leading, spacing: 1) {
              Text("Free Layer (Allow Main Track Gaps)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(MacTheme.textSecondary)
              Text("Move clips freely without magnetic ripple snapping")
                .font(.system(size: 9.5))
                .foregroundStyle(MacTheme.textMuted)
            }
            Spacer()
            Toggle("", isOn: $freeLayerEnabled)
              .labelsHidden()
              .tint(MacTheme.accent)
          }

          HStack {
            VStack(alignment: .leading, spacing: 1) {
              Text("Proxy Preview Mode (540p)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(MacTheme.textSecondary)
              Text("Lighter playback for 4K/multi-cam; exports use originals")
                .font(.system(size: 9.5))
                .foregroundStyle(MacTheme.textMuted)
            }
            Spacer()
            Toggle("", isOn: $proxyPreviewEnabled)
              .labelsHidden()
              .tint(MacTheme.accent)
          }

          HStack {
            Text("Play sound when export completes")
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(MacTheme.textSecondary)
            Spacer()
            Toggle("", isOn: $exportSound)
              .labelsHidden()
              .tint(MacTheme.accent)
          }

          HStack {
            VStack(alignment: .leading, spacing: 1) {
              Text("Temporary Cache")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(MacTheme.textSecondary)
              Text(cacheReadout)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(cacheBusyNote || cacheClearedNote ? MacTheme.accentText : MacTheme.textMuted)
            }
            Spacer()
            Button {
              clearTemporaryCache()
            } label: {
              Text("Clear Cache")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(MacTheme.textPrimary)
                .padding(.horizontal, 10).frame(height: 24)
                .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            // (a save reads these caches as it renders: it finishes first)
            .disabled(model.saving)
            .opacity(model.saving ? 0.45 : 1)
          }
        }
      }
      .padding(18)
      }
      .frame(maxHeight: 540)
      .background(MacTheme.panelBg)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      HStack(spacing: 10) {
        Spacer()
        Button("Cancel") { isPresented = false }
          .buttonStyle(.plain)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(MacTheme.textSecondary)
          .padding(.horizontal, 14).frame(height: 30)
          .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
          .keyboardShortcut(.cancelAction)

        Button(action: applyAndClose) {
          Text("Save")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(MacTheme.accentForeground)
            .padding(.horizontal, 20).frame(height: 30)
            .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
      }
      .padding(.horizontal, 16)
      .frame(height: 50)
      .background(MacTheme.headerBg)
    }
    .frame(width: 480)
    .background(MacTheme.panelBg)
    .macControls()
    .presentationSizing(.fitted)
    .onAppear {
      draftTitle = model.store.title
      let currentRatio = model.desktopCanvasAdapts ? "Original" : (model.ratioLit ?? "Original")
      selectedRatio = currentRatio
      initialRatio = currentRatio
      let exp = model.store.settings.export(format: model.format)
      let q = ProjectStore.Quality(shortSide: exp.shortSide)
      initialQuality = q
      selectedQuality = q
      selectedFPS = exp.fpsStop
      initialFPS = exp.fpsStop
      saveHDR = model.store.settings.savesHDR
      let storedImg = UserDefaults.standard.double(forKey: "mac.defaultImageDuration")
      defaultImageDur = storedImg >= 0.5 && storedImg <= 60 ? storedImg : 3.0
      targetLoudness = desktop.targetLoudnessLUFS
      exportSound = UserDefaults.standard.bool(forKey: "mac.exportCompleteSound")
      freeLayerEnabled = !desktop.mainTrackMagnet
      proxyPreviewEnabled = desktop.previewQuality == .performance
      initialProxyPreview = proxyPreviewEnabled
      selectedCutoutModel = desktop.cutoutModel
      initialCutoutModel = selectedCutoutModel
      cacheClearedNote = false
      cacheBusyNote = false
    }
    .task {
      hasHDRFootage = await model.showsHDRFootage()
      cacheBytes = await Task.detached(priority: .utility) { Self.measureTempCacheBytes() }.value
    }
  }

  private var cacheReadout: String {
    if cacheBusyNote { return "A render is running. Try again when it finishes" }
    if cacheClearedNote { return "Cache cleared" }
    return ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file)
  }

  private nonisolated static func measureTempCacheBytes() -> Int64 {
    let fm = FileManager.default
    let caches = AppFolders.caches
    return measureCacheBytes(caches: caches, tmp: fm.temporaryDirectory)
  }

  /// The folders the editor keeps what it can make again in: the preview's working copies, waveforms, filmstrip
  /// pictures, made sounds and captured graphics frames. A project's renders/chunks is left out on purpose: it is that
  /// project's render reuse store, and emptying it makes its next save render the whole video again.
  nonisolated static func cacheFolders(caches: URL, tmp: URL) -> [URL] {
    let inCaches = ["timeline-preview-copies", "timeline-waveforms", "timeline-filmstrip",
                    "timeline-voice-filters", "timeline-clean-voice", "hf-frames"]
    let inTmp = ["curved-sound", "va-channel-audio"]
    var out: [URL] = inCaches.map { caches.appendingPathComponent($0, isDirectory: true) }
    out += inTmp.map { tmp.appendingPathComponent($0, isDirectory: true) }
    return out
  }

  private nonisolated static func regularFiles(under folder: URL) -> [URL] {
    let fm = FileManager.default
    guard let e = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) else { return [] }
    var out: [URL] = []
    for case let url as URL in e {
      let isFile: Bool = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
      if isFile { out.append(url) }
    }
    return out
  }

  /// The files in the cache folders, except one still being written (a ".part." name). Files only: the folders stay,
  /// because an open editor's caches write into them without making them again.
  nonisolated static func cacheFiles(caches: URL, tmp: URL) -> [URL] {
    var out: [URL] = []
    for folder in cacheFolders(caches: caches, tmp: tmp) { out += regularFiles(under: folder) }
    return out.filter { !$0.lastPathComponent.contains(".part.") }
  }

  /// Work folders this app left in tmp over an hour ago (an export of a range, a GIF or the sound, a backup, a staged
  /// drop): the age rule Exporter.clearOldFolders uses, so one in use now is never taken. Only "<prefix><UUID>" names
  /// this app makes: the Mac app is not sandboxed, so its tmp folder is the one every other app uses too.
  nonisolated static func staleTempItems(tmp: URL, olderThan age: TimeInterval = 3600, now: Date = Date()) -> [URL] {
    let prefixes = ["range-mp4-", "gif-", "sound-only-", "project-backup-", "va-drop-"]
    let keys: [URLResourceKey] = [.creationDateKey, .contentModificationDateKey]
    let items: [URL] = (try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: keys)) ?? []
    return items.filter { item in
      let name = item.lastPathComponent
      guard let prefix = prefixes.first(where: { name.hasPrefix($0) }) else { return false }
      guard UUID(uuidString: String(name.dropFirst(prefix.count))) != nil else { return false }
      guard let values = try? item.resourceValues(forKeys: Set(keys)),
            let made = values.creationDate, let changed = values.contentModificationDate else { return false }
      return now.timeIntervalSince(made) > age && now.timeIntervalSince(changed) > age
    }
  }

  /// What Clear Cache frees: the cache files and the stale work folders.
  nonisolated static func measureCacheBytes(caches: URL, tmp: URL, now: Date = Date()) -> Int64 {
    var files = cacheFiles(caches: caches, tmp: tmp)
    for item in staleTempItems(tmp: tmp, now: now) { files += regularFiles(under: item) }
    var total: Int64 = 0
    for url in files {
      if let sz = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize { total += Int64(sz) }
    }
    return total
  }

  nonisolated static func clearCaches(caches: URL, tmp: URL, now: Date = Date(), includeWorkFolders: Bool = true) {
    let fm = FileManager.default
    for url in cacheFiles(caches: caches, tmp: tmp) { try? fm.removeItem(at: url) }
    if includeWorkFolders {
      for item in staleTempItems(tmp: tmp, now: now) { try? fm.removeItem(at: item) }
    }
  }

  private func clearTemporaryCache() {
    // a save, or any other render under way, reads these caches as it goes: nothing is taken from under it
    guard !model.saving, !Exporter.shared.lockHeld else { cacheBusyNote = true; return }
    cacheBusyNote = false
    Task {
      await Task.detached(priority: .utility) {
        let fm = FileManager.default
        Self.clearCaches(caches: AppFolders.caches, tmp: fm.temporaryDirectory)
      }.value
      // the open preview was playing some of those files: it is made again, and they with it
      model.forgetPreviewCopies()
      await model.remakePreview()
      cacheBytes = await Task.detached(priority: .utility) { Self.measureTempCacheBytes() }.value
      cacheClearedNote = true
    }
  }

  /// Target loudness and the cut-out model go through the editor's state (which saves them), so the inspector's
  /// Normalize and the cut-out jobs follow at once. The model is written only when changed here.
  static func applyPreferences(loudness: Double, cutout: MacCutoutModel, initialCutout: MacCutoutModel, to desktop: MacEditorState) {
    if abs(desktop.targetLoudnessLUFS - loudness) > 0.01 { desktop.targetLoudnessLUFS = loudness }
    if cutout != initialCutout { desktop.cutoutModel = cutout }
  }

  /// Resolution and Frame Rate are written only when changed here. The dialog shows the nearest button for a size or
  /// rate it has none for (a custom size, an edit at 15 fps), and saving that back would change the export unasked.
  static func applyExportChoices(_ s: inout ProjectStore.VideoSettings, quality: ProjectStore.Quality, initialQuality: ProjectStore.Quality,
                                 fps: Int, initialFPS: Int, editFPS: Int) {
    if quality != initialQuality {
      s.quality = quality.rawValue
      s.qualityPicked = true
      s.qualityAutoMatched = nil
    }
    if fps != initialFPS { s.pickExportFPS(fps, editFPS: editFPS) }
  }

  /// What the dialog says when its Proxy Preview switch changes the preview: on, with the size it previews at, or off.
  @MainActor static func proxyPreviewMessage(quality: MacPreviewQuality, format: EditDocument.Format) -> String {
    guard quality == .performance else { return "Proxy preview off" }
    let sz = TimelineEditorModel.previewRenderSize(for: format, quality: quality)
    return "Proxy preview on" + (sz.map { " (\(Int($0.width))×\(Int($0.height)))" } ?? "")
  }

  private func applyAndClose() {
    UserDefaults.standard.set(defaultImageDur, forKey: "mac.defaultImageDuration")
    Self.applyPreferences(loudness: targetLoudness, cutout: selectedCutoutModel, initialCutout: initialCutoutModel, to: desktop)
    UserDefaults.standard.set(exportSound, forKey: "mac.exportCompleteSound")
    let nextMagnet = !freeLayerEnabled
    if desktop.mainTrackMagnet != nextMagnet {
      desktop.mainTrackMagnet = nextMagnet
      model.mainTrackMagnet = nextMagnet
    }
    if proxyPreviewEnabled != initialProxyPreview {
      let nextQuality: MacPreviewQuality = proxyPreviewEnabled ? .performance : .quality
      if desktop.previewQuality != nextQuality {
        desktop.previewQuality = nextQuality
        model.setPreviewQuality(nextQuality)
        // Say so, as the Player menu does for the same switch: nothing else on screen shows that it took.
        model.show(Self.proxyPreviewMessage(quality: nextQuality, format: model.format), for: 1.6)
      }
    }
    let trimmed = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty && trimmed != model.store.title {
      _ = model.store.rename(trimmed)
    }
    if selectedRatio != initialRatio {
      onPickRatio(selectedRatio)
    }
    var s = model.store.settings
    Self.applyExportChoices(&s, quality: selectedQuality, initialQuality: initialQuality,
                            fps: selectedFPS, initialFPS: initialFPS, editFPS: model.format.fps)
    if hasHDRFootage {
      s.exportHDR = saveHDR ? true : false
    }
    if s != model.store.settings {
      model.store.settings = s
      model.store.saveMeta()
      onChanged()
    }
    isPresented = false
  }
}

extension TimelineEditorModel {
  /// A new video with nothing on its main track yet: its size is still to come from the first clip put in it, so the
  /// desktop's read-outs (Modify, Details, the player's ratio label) say that and not the 9:16 it starts at.
  var desktopCanvasAdapts: Bool { cut.pieces.isEmpty && takesFirstShape }
  var desktopRatioReadout: String { desktopCanvasAdapts ? Self.originalRatio : Self.ratioName(cut) }
  var desktopResolutionReadout: String {
    desktopCanvasAdapts ? "Adapted" : "\(cut.shape.width) × \(cut.shape.height)"
  }
}

/// What Details says about the settings Modify changes, so the two agree.
enum MacProjectDetails {
  /// The rate the video is saved at (Modify's Frame Rate). The timeline, ruler and frame stepping stay on the edit's
  /// own rate, so that is named beside it when the two differ.
  static func frameRateText(exportFPS: Int, editFPS: Int) -> String {
    if exportFPS == editFPS { return String(format: "%.2ffps", Double(editFPS)) }
    return String(format: "%.2ffps export · timeline %d", Double(exportFPS), editFPS)
  }
  /// HDR only when the edit shows HDR footage and the HDR switch is on, as the save has it.
  static func colorSpaceText(hdrFootage: Bool, savesHDR: Bool) -> String {
    hdrFootage && savesHDR ? "HDR (HLG)" : "Rec. 709 SDR"
  }
}

// MARK: - Drag-to-Replace Clip Confirmation Dialog

struct MacReplaceClipDialog: View {
  let pending: MacPendingReplaceClip
  let fps: Int
  let onReplace: (_ startTime: Double, _ keepEffects: Bool) -> Void
  let onInsertAsNew: () -> Void
  let onCancel: () -> Void

  @State private var startTime: Double = 0
  @State private var sourceDuration: Double = 5
  @State private var keepOriginalEffects = true
  @State private var previewImage: UIImage?
  @State private var stripThumbs: [UIImage] = []
  @State private var dragBaseStart: Double?

  private var maxStart: Double {
    max(0, sourceDuration - min(sourceDuration, pending.targetDuration))
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("Replace")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(MacTheme.textPrimary)
        Spacer()
        Button(action: onCancel) {
          Image(systemName: "xmark")
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 22, height: 22)
            .background(MacTheme.controlBg, in: Circle())
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 14)
      .frame(height: 38)
      .background(MacTheme.headerBg)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      VStack(spacing: 12) {
        // Preview frame of the incoming clip at the chosen sub-clip start
        ZStack {
          RoundedRectangle(cornerRadius: 6)
            .fill(Color.black)
          if let img = previewImage {
            Image(uiImage: img)
              .resizable()
              .scaledToFit()
          } else {
            ProgressView().tint(MacTheme.accent)
          }
        }
        .frame(height: 188)
        .clipShape(RoundedRectangle(cornerRadius: 6))

        // Duration-matched draggable filmstrip sub-clip selector
        if pending.clip.kind == .video && sourceDuration > 0.1 {
          VStack(spacing: 5) {
            GeometryReader { geo in
              let totalW = max(1, geo.size.width)
              let winFrac = min(1.0, max(0.12, pending.targetDuration / max(0.1, sourceDuration)))
              let winW = totalW * CGFloat(winFrac)
              let maxX = max(0, totalW - winW)
              let winX = maxStart > 0 ? CGFloat(startTime / maxStart) * maxX : 0

              ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                  if stripThumbs.isEmpty {
                    Rectangle().fill(MacTheme.windowBg)
                  } else {
                    ForEach(Array(stripThumbs.enumerated()), id: \.offset) { _, img in
                      Image(uiImage: img)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                    }
                  }
                }
                .frame(width: totalW, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .opacity(0.42)

                // Highlighted active replacement window
                RoundedRectangle(cornerRadius: 4)
                  .fill(Color.white.opacity(0.14))
                  .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.white, lineWidth: 1.75))
                  .frame(width: winW, height: 34)
                  .offset(x: winX)
                  .macCursor(.openHand)
                  .gesture(
                    DragGesture(minimumDistance: 1)
                      .onChanged { g in
                        let base = dragBaseStart ?? startTime
                        if dragBaseStart == nil { dragBaseStart = base }
                        guard maxX > 0 else { return }
                        let deltaSec = Double(g.translation.width / maxX) * maxStart
                        startTime = min(maxStart, max(0, base + deltaSec))
                      }
                      .onEnded { _ in
                        dragBaseStart = nil
                        Task { await loadPreviewFrame(at: startTime) }
                      }
                  )
              }
            }
            .frame(height: 34)

            HStack {
              Text("In: \(TimelineEditor.frameClock(startTime, fps: max(1, fps)))")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(MacTheme.textMuted)
              Spacer()
              Text(TimelineEditor.frameClock(min(sourceDuration, pending.targetDuration), fps: max(1, fps)))
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(MacTheme.textPrimary)
              Spacer()
              Text("Clip: \(TimelineEditor.frameClock(sourceDuration, fps: max(1, fps)))")
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(MacTheme.textMuted)
            }
          }
        }

        // Bottom controls: [✓] Use the original video effect | Insert new | Replace clip | Cancel
        HStack(spacing: 8) {
          Button { keepOriginalEffects.toggle() } label: {
            HStack(spacing: 5) {
              Image(systemName: keepOriginalEffects ? "checkmark.square.fill" : "square")
                .font(.system(size: 12))
                .foregroundStyle(keepOriginalEffects ? MacTheme.accentText : MacTheme.textMuted)
              Text("Use the original video effect")
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.textSecondary)
            }
          }
          .buttonStyle(.plain)

          Spacer(minLength: 4)

          Button("Insert New", action: onInsertAsNew)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(MacTheme.textSecondary)
            .padding(.horizontal, 10).frame(height: 28)
            .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
            .buttonStyle(.plain)

          Button("Replace clip") {
            onReplace(startTime, keepOriginalEffects)
          }
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(MacTheme.accentForeground)
          .padding(.horizontal, 12).frame(height: 28)
          .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
          .buttonStyle(.plain)

          Button("Cancel", action: onCancel)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(MacTheme.textSecondary)
            .padding(.horizontal, 10).frame(height: 28)
            .background(MacTheme.buttonBg, in: RoundedRectangle(cornerRadius: 5))
            .buttonStyle(.plain)
        }
      }
      .padding(14)
    }
    .frame(width: 470)
    .background(MacTheme.panelBg)
    .macControls()
    .presentationSizing(.fitted)
    .onAppear {
      startTime = max(0, pending.initialStart)
    }
    .task(id: pending.id) {
      await loadClipMedia()
    }
  }

  private func loadClipMedia() async {
    if pending.clip.kind == .photo {
      let url = pending.clip.file
      let img = await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: url.path) }.value
      previewImage = img
      sourceDuration = pending.targetDuration
      return
    }
    let asset = AVURLAsset(url: pending.clip.file)
    let dur = (try? await asset.load(.duration).seconds) ?? pending.targetDuration
    sourceDuration = dur.isFinite && dur > 0.1 ? dur : pending.targetDuration
    startTime = min(maxStart, max(0, pending.initialStart))
    await loadPreviewFrame(at: startTime)
    let total = sourceDuration
    let thumbs = await Task.detached(priority: .utility) { () -> [UIImage] in
      let gen = AVAssetImageGenerator(asset: asset)
      gen.appliesPreferredTrackTransform = true
      gen.maximumSize = CGSize(width: 160, height: 90)
      var out: [UIImage] = []
      let count = 6
      for k in 0..<count {
        let t = total * (Double(k) + 0.5) / Double(count)
        if let cg = try? gen.copyCGImage(at: CMTime(seconds: t, preferredTimescale: 600), actualTime: nil) {
          out.append(UIImage(cgImage: cg))
        }
      }
      return out
    }.value
    stripThumbs = thumbs
  }

  private func loadPreviewFrame(at sec: Double) async {
    guard pending.clip.kind == .video else { return }
    let asset = AVURLAsset(url: pending.clip.file)
    let img = await Task.detached(priority: .userInitiated) { () -> UIImage? in
      let gen = AVAssetImageGenerator(asset: asset)
      gen.appliesPreferredTrackTransform = true
      gen.maximumSize = CGSize(width: 640, height: 360)
      gen.requestedTimeToleranceBefore = CMTime(seconds: 0.15, preferredTimescale: 600)
      gen.requestedTimeToleranceAfter = CMTime(seconds: 0.15, preferredTimescale: 600)
      guard let cg = try? gen.copyCGImage(at: CMTime(seconds: sec, preferredTimescale: 600), actualTime: nil) else { return nil }
      return UIImage(cgImage: cg)
    }.value
    if let img { previewImage = img }
  }
}
