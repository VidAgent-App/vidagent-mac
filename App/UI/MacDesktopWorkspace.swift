// The VidAgent desktop editor workspace (4-pane floating-card NLE + Vertical 50/50 Split):
// Adaptive Obsidian-Gold Dark (#0B0B0E / #141419 / VA.gold) AND macOS Light Mode (#EFEFF4 / #FFFFFF / deep gold),
// framing 4 rounded pane cards (Browser, cinema-dark Player, Contextual Inspector, Full-Width Desktop Timeline).
import SwiftUI
import UIKit
import VideoAgentCore

/// Adaptive Obsidian-Gold Dark + macOS Light Mode design tokens & geometry for the desktop editor.
enum MacTheme {
  private static func pair(dark: UIColor, light: UIColor) -> Color {
    Color(UIColor { $0.userInterfaceStyle == .light ? light : dark })
  }

  /// Window backdrop, top bar, inter-card gutters, recessed search/numeric inputs.
  static let windowBg = pair(
    dark: UIColor(red: 0.043, green: 0.043, blue: 0.055, alpha: 1),
    light: UIColor(red: 0.937, green: 0.937, blue: 0.957, alpha: 1)
  )
  /// Floating panel card surface.
  static let panelBg = pair(
    dark: UIColor(red: 0.078, green: 0.078, blue: 0.098, alpha: 1),
    light: .white
  )
  /// Cinema-dark preview stage backdrop (always dark so editors judge exposure & color accurately even in Light Mode).
  static let stageBg = Color(red: 0.039, green: 0.039, blue: 0.051)
  /// Top header strip inside Browser, Player, Inspector & Inspector footer.
  static let headerBg = pair(
    dark: UIColor(red: 0.106, green: 0.106, blue: 0.133, alpha: 1),
    light: UIColor(red: 0.969, green: 0.969, blue: 0.980, alpha: 1)
  )
  /// Subtle elevated control fills & Cover tile.
  static let controlBg = pair(
    dark: UIColor(red: 0.141, green: 0.141, blue: 0.180, alpha: 1),
    light: UIColor(red: 0.918, green: 0.918, blue: 0.941, alpha: 1)
  )
  /// Secondary action buttons like Modify / Export Settings.
  static let buttonBg = pair(
    dark: UIColor(red: 0.196, green: 0.196, blue: 0.243, alpha: 1),
    light: UIColor(red: 0.875, green: 0.875, blue: 0.910, alpha: 1)
  )
  /// Recessed active toggle pill on timeline toolbar.
  static let toggleWell = pair(
    dark: UIColor(red: 0.067, green: 0.067, blue: 0.086, alpha: 1),
    light: UIColor(red: 0.894, green: 0.894, blue: 0.925, alpha: 1)
  )
  /// Crisp inner divider between panes & headers.
  static let hairline = pair(
    dark: UIColor(red: 0.027, green: 0.027, blue: 0.035, alpha: 1),
    light: UIColor(red: 0.831, green: 0.831, blue: 0.875, alpha: 1)
  )
  /// Subtle section divider inside inspector & menus.
  static let subtleLine = pair(
    dark: UIColor.white.withAlphaComponent(0.09),
    light: UIColor.black.withAlphaComponent(0.09)
  )
  /// Primary accent fill: unified Obsidian-Gold (WCAG AAA with `.black` foreground).
  static let accent = pair(
    dark: UIColor(red: 1.0, green: 0.77, blue: 0.0, alpha: 1),
    light: UIColor(red: 0.92, green: 0.68, blue: 0.0, alpha: 1)
  )
  /// Accent color for small text & icons on panel/window backgrounds (deep bronze in Light Mode for >= 5.5:1 contrast).
  static let accentText = VA.accent
  /// High-contrast foreground text on primary accent buttons (obsidian black on gold in both Dark & Light Mode).
  static let accentForeground: Color = .black
  /// Primary crisp text.
  static let textPrimary = pair(
    dark: UIColor(red: 0.961, green: 0.961, blue: 0.969, alpha: 1),
    light: UIColor(red: 0.086, green: 0.086, blue: 0.102, alpha: 1)
  )
  /// Secondary values & inactive tab text/icons.
  static let textSecondary = pair(
    dark: UIColor(red: 0.765, green: 0.765, blue: 0.812, alpha: 1),
    light: UIColor(red: 0.302, green: 0.302, blue: 0.349, alpha: 1)
  )
  /// Dim metadata labels & placeholders (>= 5.0:1 WCAG AA contrast on Light Mode `windowBg` & `controlBg`).
  static let textMuted = pair(
    dark: UIColor(red: 0.510, green: 0.510, blue: 0.565, alpha: 1),
    light: UIColor(red: 0.365, green: 0.365, blue: 0.415, alpha: 1)
  )
  /// Time ruler ticks & timecode labels.
  static let rulerTick = pair(
    dark: UIColor(red: 0.455, green: 0.455, blue: 0.510, alpha: 1),
    light: UIColor(red: 0.380, green: 0.380, blue: 0.430, alpha: 1)
  )
  /// Adaptive timeline scrollbar tracks & thumbs (visible on both dark charcoal and Light Mode white panels).
  static let scrollbarTrack = pair(
    dark: UIColor.white.withAlphaComponent(0.045),
    light: UIColor.black.withAlphaComponent(0.06)
  )
  static let scrollbarTrackActive = pair(
    dark: UIColor.white.withAlphaComponent(0.10),
    light: UIColor.black.withAlphaComponent(0.12)
  )
  static let scrollbarThumb = pair(
    dark: UIColor.white.withAlphaComponent(0.30),
    light: UIColor.black.withAlphaComponent(0.28)
  )
  static let scrollbarThumbHover = pair(
    dark: UIColor.white.withAlphaComponent(0.52),
    light: UIColor.black.withAlphaComponent(0.48)
  )
  /// Video clip top filename/duration header (warm slate-gold on Obsidian-Gold timeline).
  static let clipHeaderTeal = Color(red: 0.175, green: 0.215, blue: 0.275)
  /// Video clip inline audio waveform strip.
  static let clipWaveBg = Color(red: 0.115, green: 0.180, blue: 0.270)
  /// Video clip waveform peak bars.
  static let clipWaveFg = Color(red: 0.380, green: 0.675, blue: 0.920)

  static let panelRadius: CGFloat = 10
  static let headerHeight: CGFloat = 44
  static let topBarHeight: CGFloat = 42
  static let gutter: CGFloat = 7
  static let outerPad: CGFloat = 7
}

struct InspectorSlider: View {
  @Binding var value: Double
  let range: ClosedRange<Double>
  var tint: Color = MacTheme.accent
  var trackGradient: [Color]? = nil
  var onEditingChanged: ((Bool) -> Void)? = nil

  @State private var dragging = false
  @GestureState private var gestureActive = false

  private func finishDrag() {
    guard dragging else { return }
    dragging = false
    onEditingChanged?(false)
  }

  private var fraction: CGFloat {
    let span = range.upperBound - range.lowerBound
    guard span > 0 else { return 0 }
    return CGFloat(min(1, max(0, (value - range.lowerBound) / span)))
  }

  var body: some View {
    GeometryReader { geo in
      let knob: CGFloat = 10
      let barH: CGFloat = 2
      let trackW = max(1, geo.size.width - knob)
      let x = fraction * trackW
      ZStack(alignment: .leading) {
        if let grad = trackGradient, grad.count >= 2 {
          Capsule()
            .fill(LinearGradient(colors: grad, startPoint: .leading, endPoint: .trailing))
            .frame(height: 3.5)
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
            .padding(.horizontal, knob / 2)
        } else {
          Capsule()
            .fill(MacTheme.textMuted.opacity(0.32))
            .frame(height: barH)
            .padding(.horizontal, knob / 2)

          Capsule()
            .fill(tint)
            .frame(width: max(0, x + knob / 2), height: barH)
            .padding(.leading, knob / 2)
        }

        Circle()
          .fill(.white)
          .frame(width: knob, height: knob)
          .overlay(Circle().strokeBorder(Color.black.opacity(0.28), lineWidth: 0.75))
          .shadow(color: .black.opacity(0.35), radius: 1.5, y: 0.5)
          .offset(x: x)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .updating($gestureActive) { _, state, _ in state = true }
          .onChanged { g in
            if !dragging { dragging = true; onEditingChanged?(true) }
            let pct = Double(min(1, max(0, (g.location.x - knob / 2) / trackW)))
            value = range.lowerBound + pct * (range.upperBound - range.lowerBound)
          }
          .onEnded { _ in finishDrag() }
      )
      .onChange(of: gestureActive) { _, active in if !active { finishDrag() } }
      .onDisappear { finishDrag() }
    }
    .frame(height: 18)
  }
}

struct InspectorDualScrubRow: View {
  let label: String
  @Binding var xValue: Double
  @Binding var yValue: Double
  let xRange: ClosedRange<Double>
  let yRange: ClosedRange<Double>
  var displayScale: Double = 1
  let xFormatted: String
  let yFormatted: String
  var keyframeModel: TimelineEditorModel? = nil
  var onStart: (() -> Void)? = nil
  var onCommit: () -> Void = {}
  var onCommitX: (() -> Void)? = nil
  var onCommitY: (() -> Void)? = nil

  var body: some View {
    HStack(spacing: 6) {
      Text(label)
        .font(.system(size: 11))
        .foregroundStyle(MacTheme.textSecondary)
        .frame(width: 76, alignment: .leading)
        .lineLimit(1)
        .minimumScaleFactor(0.85)

      HStack(spacing: 4) {
        Text("X")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(MacTheme.textMuted)
        InspectorValuePill(value: $xValue, range: xRange, displayScale: displayScale, formatted: xFormatted) { editing in
          if editing { onStart?() } else { (onCommitX ?? onCommit)() }
        }
      }

      Spacer(minLength: 2)

      HStack(spacing: 4) {
        Text("Y")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(MacTheme.textMuted)
        InspectorValuePill(value: $yValue, range: yRange, displayScale: displayScale, formatted: yFormatted) { editing in
          if editing { onStart?() } else { (onCommitY ?? onCommit)() }
        }
      }

      if let keyframeModel {
        InspectorKeyframeDiamond(model: keyframeModel, row: label)
      }
    }
  }
}

/// Studio desktop color selector row: native ColorPicker + live Eyedropper + Hex badge + saved custom colors + swatches.
struct MacColorPaletteRow: View {
  let label: String?
  let currentHex: String?
  var eyedrop: ((@escaping (String) -> Void) -> Void)? = nil
  var onLivePick: ((String) -> Void)? = nil
  var onCommitLive: ((String) -> Void)? = nil
  let onPick: (String) -> Void

  @AppStorage("myColors") private var mineList = ""
  @State private var wheelPendingHex: String? = nil
  @State private var wheelCommitTask: Task<Void, Never>? = nil
  private var mine: [String] { mineList.split(separator: ",").map(String.init) }

  private func flushWheelCommit() {
    wheelCommitTask?.cancel()
    wheelCommitTask = nil
    guard let pending = wheelPendingHex else { return }
    wheelPendingHex = nil
    (onCommitLive ?? onPick)(pending)
  }

  private func pickDiscrete(_ hex: String) {
    flushWheelCommit()
    onPick(hex)
  }

  var body: some View {
    let hexText = (currentHex ?? "#ffffff").uppercased()
    let activeColor = Color(css: currentHex) ?? .white
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        if let label {
          Text(label)
            .font(.system(size: 11))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 62, alignment: .leading)
            .lineLimit(1)
        }

        ColorPicker("", selection: Binding(
          get: { activeColor },
          set: { col in
            guard let hex = UIColor(col).hexString else { return }
            if hex.lowercased() == (currentHex ?? "#ffffff").lowercased(), wheelPendingHex == nil { return }
            if let onLivePick {
              onLivePick(hex)
              wheelPendingHex = hex
              wheelCommitTask?.cancel()
              wheelCommitTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                flushWheelCommit()
              }
            } else {
              onPick(hex)
            }
          }
        ), supportsOpacity: false)
        .labelsHidden()
        .frame(width: 24, height: 22)

        Text(hexText.prefix(7))
          .font(.system(size: 10, weight: .medium).monospaced())
          .foregroundStyle(MacTheme.textSecondary)
          .padding(.horizontal, 6).frame(height: 22)
          .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 4))

        if let eyedrop {
          Button {
            eyedrop { pickedHex in pickDiscrete(pickedHex) }
          } label: {
            Image(systemName: "eyedropper")
              .font(.system(size: 10.5, weight: .medium))
              .foregroundStyle(MacTheme.textPrimary)
              .frame(width: 24, height: 22)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
          }
          .buttonStyle(.plain)
          .help("Sample color from video frame")
        }

        let norm = (currentHex ?? "#ffffff").lowercased()
        let canSave = norm.hasPrefix("#") && norm.count == 7 && !mine.contains(norm)
        Button {
          guard canSave else { return }
          mineList = ([norm] + mine).prefix(TextColorRow.mostMine).joined(separator: ",")
        } label: {
          Image(systemName: "plus")
            .font(.system(size: 9.5, weight: .bold))
            .foregroundStyle(canSave ? MacTheme.textPrimary : MacTheme.textMuted.opacity(0.4))
            .frame(width: 22, height: 22)
            .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .disabled(!canSave)
        .help("Save to custom colors")

        Spacer(minLength: 0)
      }

      ScrollView(.horizontal, showsIndicators: false) {
        let sw: CGFloat = 18
        HStack(spacing: 5) {
          ForEach(mine, id: \.self) { hex in
            let on = (currentHex ?? "#ffffff").lowercased() == hex
            Button { pickDiscrete(hex) } label: {
              Circle()
                .fill(Color(css: hex) ?? .white)
                .frame(width: sw, height: sw)
                .overlay(Circle().strokeBorder(on ? MacTheme.accent : Color.white.opacity(0.2), lineWidth: on ? 2 : 1))
            }
            .buttonStyle(.plain)
            .contextMenu {
              Button("Remove Custom Color", role: .destructive) {
                mineList = mine.filter { $0 != hex }.joined(separator: ",")
              }
            }
          }
          if !mine.isEmpty {
            Rectangle().fill(MacTheme.subtleLine).frame(width: 1, height: 14).padding(.horizontal, 2)
          }
          ForEach(TextColorRow.swatches, id: \.self) { hex in
            let on = (currentHex ?? "#ffffff").lowercased() == hex
            Button { pickDiscrete(hex) } label: {
              Circle()
                .fill(Color(css: hex) ?? .white)
                .frame(width: sw, height: sw)
                .overlay(Circle().strokeBorder(on ? MacTheme.accent : Color.white.opacity(0.18), lineWidth: on ? 2 : 1))
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.vertical, 1)
      }
    }
    .onDisappear { flushWheelCommit() }
  }
}

/// or double-click to type an exact value (Enter commits, Esc cancels).
struct InspectorValuePill: View {
  @Binding var value: Double
  let range: ClosedRange<Double>
  /// Converts internal slider value to the user-facing number (e.g. 1.0 -> 100 for %).
  var displayScale: Double = 1
  var suffix: String = ""
  var formatted: String
  var onEditingChanged: ((Bool) -> Void)? = nil
  /// A typed number outside the range is turned away (`onRejected` says so) instead of pulled to the nearest end: for a
  /// row where the pull would be a surprise. Off for every row that doesn't ask; dragging always stays in the range.
  var rejectOutOfRange = false
  var onRejected: (() -> Void)? = nil

  @State private var editing = false
  @State private var draft = ""
  @State private var dragStartVal: Double?
  @GestureState private var gestureActive = false
  @State private var hovering = false
  @FocusState private var focused: Bool

  private func finishDrag() {
    guard dragStartVal != nil else { return }
    dragStartVal = nil
    onEditingChanged?(false)
  }

  var body: some View {
    Group {
      if editing {
        TextField("", text: $draft)
          .textFieldStyle(.plain)
          .multilineTextAlignment(.center)
          .font(.system(size: 10.5, weight: .medium).monospacedDigit())
          .foregroundStyle(MacTheme.textPrimary)
          .tint(MacTheme.accent)
          .focused($focused)
          .onSubmit { commitDraft() }
          .onKeyPress(.escape) { editing = false; return .handled }
          .onChange(of: focused) { _, isFoc in if !isFoc && editing { commitDraft() } }
      } else {
        Text(formatted)
          .font(.system(size: 10.5, weight: .medium).monospacedDigit())
          .foregroundStyle(dragStartVal != nil ? MacTheme.accentText : MacTheme.textPrimary)
          .lineLimit(1)
          .contentShape(Rectangle())
          .onHover { hovering = $0 }
          .onTapGesture(count: 2) {
            let shown = value * displayScale
            draft = abs(shown - shown.rounded()) < 0.05 ? "\(Int(shown.rounded()))" : String(format: "%.1f", shown)
            editing = true
            DispatchQueue.main.async { focused = true }
          }
          .gesture(
            DragGesture(minimumDistance: 3)
              .updating($gestureActive) { _, state, _ in state = true }
              .onChanged { g in
                if dragStartVal == nil { dragStartVal = value; onEditingChanged?(true) }
                let span = range.upperBound - range.lowerBound
                let delta = Double(g.translation.width) / 140.0 * span
                value = min(range.upperBound, max(range.lowerBound, (dragStartVal ?? value) + delta))
              }
              .onEnded { _ in finishDrag() }
          )
          .onChange(of: gestureActive) { _, active in if !active { finishDrag() } }
          .onDisappear { finishDrag() }
          .help("Drag horizontally to scrub, or double-click to type")
      }
    }
    .frame(width: 50, height: 22)
    .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 4))
    .overlay(
      RoundedRectangle(cornerRadius: 4)
        .strokeBorder(editing || dragStartVal != nil ? MacTheme.accent : (hovering ? Color.white.opacity(0.18) : Color.clear), lineWidth: 1)
    )
  }

  /// The number in what was typed, with or without the unit the field shows ("-3 dB", "120%", "1.5x", "0.3s"), with a
  /// typographic minus or a decimal comma; nil when there is none (a value typed with "dB" was dropped without a word).
  nonisolated static func parseDraft(_ draft: String) -> Double? {
    var text = draft.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    text = text.replacingOccurrences(of: "\u{2212}", with: "-")
    for unit in ["db", "%", "°", "×", "x", "s", " "] {
      text = text.replacingOccurrences(of: unit, with: "")
    }
    text = text.replacingOccurrences(of: ",", with: ".")
    guard let parsed = Double(text), parsed.isFinite else { return nil }
    return parsed
  }

  private func commitDraft() {
    editing = false
    guard let typed = Self.committed(draft, range: range, displayScale: displayScale, rejectOutOfRange: rejectOutOfRange) else {
      if rejectOutOfRange { onRejected?() }
      return
    }
    onEditingChanged?(true)
    value = typed
    onEditingChanged?(false)
  }

  /// What a typed draft sets: nil when it isn't a number (or, with `rejectOutOfRange`, when it's outside the range),
  /// else the number kept inside the range.
  nonisolated static func committed(_ draft: String, range: ClosedRange<Double>, displayScale: Double, rejectOutOfRange: Bool) -> Double? {
    guard let parsed = parseDraft(draft), displayScale != 0 else { return nil }
    let wanted = parsed / displayScale
    if rejectOutOfRange && !range.contains(wanted) { return nil }
    return min(range.upperBound, max(range.lowerBound, wanted))
  }
}

struct InspectorKeyframeDiamond: View {
  let model: TimelineEditorModel
  /// The row it sits on ("Scale", "Position"): lit and clicked by itself (TimelineEditorModel.toggleKeyframeRow).
  /// Nil for a section's diamond, which is the whole keyframe.
  var row: String? = nil

  var body: some View {
    PlayheadReader(model: model) { _ in
      let shown = model.keyframeButtonShows
      let keyed: Bool = row.map { model.desktopRowKeyed($0) } ?? model.onKeyframe
      let on = shown && keyed
      Button {
        if let row { model.toggleKeyframeRow(row) } else { model.desktopKeyedRows = nil; model.toggleKeyframe() }
      } label: {
        Image(systemName: on ? "diamond.fill" : "diamond")
          .font(.system(size: 9.5, weight: .semibold))
          .foregroundStyle(on ? MacTheme.accentText : (shown ? MacTheme.textMuted : MacTheme.textMuted.opacity(0.25)))
          .frame(width: 18, height: 18)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(!shown)
      .help(on ? "Remove Keyframe at Playhead" : "Add Keyframe at Playhead")
    }
  }
}

/// Top horizontal browser tabs (in desktop NLE order).
enum MacBrowserTab: String, CaseIterable, Identifiable {
  case media, audio, text, stickers, effects, transitions, captions, filters, adjustment
  var id: String { rawValue }
  /// The tabs this build has anything under: Effects only with an effects library (Offered).
  @MainActor static var offered: [MacBrowserTab] { allCases.filter { $0 != .effects || Offered.effects } }

  var title: String {
    switch self {
    case .media: "Media"
    case .audio: "Audio"
    case .text: "Text"
    case .stickers: "Stickers"
    case .effects: "Effects"
    case .transitions: "Transitions"
    case .captions: "Captions"
    case .filters: "Filters"
    case .adjustment: "Adjustment"
    }
  }

  var icon: String {
    switch self {
    case .media: "play.rectangle.on.rectangle"
    case .audio: "music.note"
    case .text: "textformat"
    case .stickers: "face.smiling"
    case .effects: "sparkles"
    case .transitions: "arrow.left.arrow.right"
    case .captions: "captions.bubble"
    case .filters: "camera.filters"
    case .adjustment: "slider.horizontal.3"
    }
  }
}

/// Active pointer tool on the desktop timeline (`A` Select, `B` Split, `[` Select Leftward, `]` Select Rightward).
enum MacTimelineTool: String, Equatable, CaseIterable {
  case select
  case blade
  case selectLeftward
  case selectRightward

  var title: String {
    switch self {
    case .select: "Select"
    case .blade: "Split"
    case .selectLeftward: "Select Leftward"
    case .selectRightward: "Select Rightward"
    }
  }

  var shortKey: String {
    switch self {
    case .select: "A"
    case .blade: "B"
    case .selectLeftward: "["
    case .selectRightward: "]"
    }
  }

  var icon: String {
    switch self {
    case .select: "cursorarrow"
    case .blade: "scissors"
    case .selectLeftward: "arrow.left.to.line"
    case .selectRightward: "arrow.right.to.line"
    }
  }
}

/// Workspace layout presets accessible from the top-right Layout dropdown.
enum MacLayoutPreset: String, CaseIterable, Identifiable {
  case defaultLayout = "Default layout"
  case mediaFirst = "Media first"
  case playerFirst = "Player first"
  case adjustmentFirst = "Adjustment first"
  case timelineFirst = "Timeline first"

  var id: String { rawValue }

  /// The pane sizes the preset sets (browser width, inspector width, timeline height). The layout menu ticks the
  /// preset whose sizes the panes have now, so the tick follows a reopened editor and goes when a divider is dragged.
  @MainActor var paneSizes: (browser: CGFloat, inspector: CGFloat, timeline: CGFloat) {
    switch self {
    case .defaultLayout:
      return (MacEditorState.defaultBrowserWidth, MacEditorState.defaultInspectorWidth, MacEditorState.defaultTimelineHeight)
    case .mediaFirst: return (460, 264, 250)
    case .playerFirst: return (240, 264, 220)
    case .adjustmentFirst: return (250, 440, 250)
    case .timelineFirst: return (320, 300, 420)
    }
  }
}

/// Media Bin display mode (Grid thumbnails vs List full-width filmstrip mini-timelines).
enum MacMediaViewMode: String, CaseIterable, Identifiable {
  case grid = "Grid"
  case list = "List"
  var id: String { rawValue }
}

/// Media Bin sort order.
enum MacMediaSort: String, CaseIterable, Identifiable {
  case dateAdded = "Date Added"
  case nameAsc = "Name (A–Z)"
  case nameDesc = "Name (Z–A)"
  case durationDesc = "Duration"
  case type = "Type"
  var id: String { rawValue }
}

/// Preview canvas zoom presets.
enum MacPreviewZoom: Hashable, CaseIterable {
  case fit, p50, p75, p100, p150, p200

  var title: String {
    switch self {
    case .fit: "Fit"
    case .p50: "50%"
    case .p75: "75%"
    case .p100: "100%"
    case .p150: "150%"
    case .p200: "200%"
    }
  }

  var scale: CGFloat? {
    switch self {
    case .fit: nil
    case .p50: 0.5
    case .p75: 0.75
    case .p100: 1.0
    case .p150: 1.5
    case .p200: 2.0
    }
  }
}

/// Logical desktop timeline lanes for track headers (mute/hide/lock).
enum MacLaneKind: String, Hashable, CaseIterable, Codable {
  case overlays, effects, main, audio, text
}

enum MacInspectorSection: String, CaseIterable, Identifiable {
  case video, audio, speed, animation, adjust
  var id: String { rawValue }
  var title: String {
    switch self {
    case .video: "Video"
    case .audio: "Audio"
    case .speed: "Speed"
    case .animation: "Animation"
    case .adjust: "Adjustment"
    }
  }
}

/// Sub-tabs inside Inspector › Video (Basic / Remove BG / Mask / Canvas).
enum MacVideoSubTab: String, CaseIterable, Identifiable {
  case basic, cutout, mask, canvas
  var id: String { rawValue }
  var title: String {
    switch self {
    case .basic: "Basic"
    case .cutout: "Remove BG"
    case .mask: "Mask"
    case .canvas: "Canvas"
    }
  }
}

/// Sub-tabs inside Inspector › Audio (Basic / Voice Changer).
enum MacAudioSubTab: String, CaseIterable, Identifiable {
  case basic, voice
  var id: String { rawValue }
  var title: String { self == .basic ? "Basic" : "Voice Changer" }
}

/// Sub-tabs inside Inspector › Speed (Standard / Curve).
enum MacSpeedSubTab: String, CaseIterable, Identifiable {
  case standard, curve
  var id: String { rawValue }
  var title: String { self == .standard ? "Standard" : "Curve" }
}

/// Sub-tabs inside Inspector › Animation (In / Out / Combo).
enum MacAnimSubTab: String, CaseIterable, Identifiable {
  case enter, exit, combo
  var id: String { rawValue }
  var title: String {
    switch self {
    case .enter: "In"
    case .exit: "Out"
    case .combo: "Combo"
    }
  }
}

/// Sub-tabs inside Inspector › Adjustment (Basic / HSL / Curves / Wheel / Filter).
enum MacAdjustSubTab: String, CaseIterable, Identifiable {
  case basic, hsl, curves, wheel, filter
  var id: String { rawValue }
  var title: String {
    switch self {
    case .basic: "Basic"
    case .hsl: "HSL"
    case .curves: "Curves"
    case .wheel: "Wheel"
    case .filter: "Filter"
    }
  }
}

/// Sub-tabs inside Inspector › Audio Track (Basic / Voice Changer / Speed).
enum MacTrackSubTab: String, CaseIterable, Identifiable {
  case basic, voice, speed
  var id: String { rawValue }
  var title: String {
    switch self {
    case .basic: "Basic"
    case .voice: "Voice Changer"
    case .speed: "Speed"
    }
  }
}

/// Top-level tabs inside Inspector when a Text layer is selected (Text | Animation).
enum MacTextTopTab: String, CaseIterable, Identifiable {
  case text, animation
  var id: String { rawValue }
  var title: String {
    switch self {
    case .text: "Text"
    case .animation: "Animation"
    }
  }
}

/// Sub-tabs inside Inspector › Text (Basic / Presets / Bubble / Effects / Templates).
enum MacTextSubTab: String, CaseIterable, Identifiable {
  case basic, presets, bubble, effects, templates
  var id: String { rawValue }
  var title: String {
    switch self {
    case .basic: "Basic"
    case .presets: "Presets"
    case .bubble: "Bubble"
    case .effects: "Effects"
    case .templates: "Templates"
    }
  }
}

/// Shared In / Out / Loop slot selector for desktop Text, Sticker, and Caption animations.
enum MacAnimSlot: String, CaseIterable, Identifiable {
  case enter, exit, loop
  var id: String { rawValue }
  var title: String {
    switch self {
    case .enter: "In"
    case .exit: "Out"
    case .loop: "Loop"
    }
  }
}

/// Top-level tabs inside Inspector when a Caption is selected (Captions | Text | Templates | Animation).
enum MacCaptionTopTab: String, CaseIterable, Identifiable {
  case captions, text, templates, animation
  var id: String { rawValue }
  var title: String {
    switch self {
    case .captions: "Captions"
    case .text: "Text"
    case .templates: "Templates"
    case .animation: "Animation"
    }
  }
}

/// Sub-tabs inside Inspector › Sticker (Basic / Animation / Tracking).
enum MacStickerSubTab: String, CaseIterable, Identifiable {
  case basic, animation, tracking
  var id: String { rawValue }
  var title: String {
    switch self {
    case .basic: return "Basic"
    case .animation: return "Animation"
    case .tracking: return "Tracking"
    }
  }
}

/// Direction for Apple Vision object motion tracking on stickers.
enum MacMotionTrackDirection: String, CaseIterable, Identifiable, Sendable {
  case both = "Both"
  case forward = "Forward"
  case backward = "Backward"
  var id: String { rawValue }
}

/// Interactive Motion Tracking configuration & yellow canvas target box state for stickers.
struct MacMotionTrackConfig: Equatable {
  var enabled = false
  var direction: MacMotionTrackDirection = .both
  var followScale = true
  var followDistance = true
  /// Normalized target box in video frame coordinates (`0...1`, origin top-left).
  var box = CGRect(x: 0.40, y: 0.38, width: 0.20, height: 0.24)
  var running = false
  var progress: Double = 0
  /// The sticker Motion track was chosen for (its token), and the stickers tracked this session: the tab's choice is
  /// each sticker's own, not one switch for all of them. Not saved: a reopened project reads None.
  var stickerToken: UUID?
  var tracked: Set<UUID> = []
  /// Whether the Tracking tab reads Motion track for this sticker: chosen for it, or tracked this session with its
  /// keyframes still there (not after an Undo or Clear took them off).
  func isOn(for token: UUID, hasKeyframes: Bool) -> Bool {
    (enabled && stickerToken == token) || (tracked.contains(token) && hasKeyframes)
  }
  /// Where the target box starts when Motion track is chosen for a sticker at (`x`, `y`) of the frame, `size` of its
  /// width wide: on the sticker, kept inside the frame.
  static func startingBox(x: Double, y: Double, size: Double) -> CGRect {
    let w = min(0.4, max(0.08, size * 0.6))
    return CGRect(x: min(1 - w, max(0, x - w / 2)), y: min(1 - w, max(0, y - w / 2)), width: w, height: w)
  }
}

/// Pending drag-from-Media-Bin clip replacement request.
struct MacPendingReplaceClip: Identifiable, Equatable {
  enum Target: Equatable {
    case piece(Int)
    case overlay(Int)
  }
  let id = UUID()
  let clip: ImportedClip
  let target: Target
  let initialStart: Double
  let targetDuration: Double
  let dropTime: Double

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.id == rhs.id && lhs.clip.id == rhs.clip.id && lhs.target == rhs.target
      && lhs.initialStart == rhs.initialStart && lhs.targetDuration == rhs.targetDuration
  }
}

/// Live video scope display modes in the Mac desktop Player HUD.
enum MacScopeMode: String, CaseIterable, Identifiable, Codable, Sendable {
  case oscilloscope
  case rgbParade
  case lumaWaveform
  case vectorscope
  var id: String { rawValue }
  var title: String {
    switch self {
    case .oscilloscope: return "All Scopes (Parade · Wave · Vector)"
    case .rgbParade: return "RGB Parade"
    case .lumaWaveform: return "Luma Waveform"
    case .vectorscope: return "Vectorscope"
    }
  }
  var shortTitle: String {
    switch self {
    case .oscilloscope: return "All"
    case .rgbParade: return "Parade"
    case .lumaWaveform: return "Luma"
    case .vectorscope: return "Vector"
    }
  }
}

/// Player preview playback quality preference (Performance priority vs Quality priority).
enum MacPreviewQuality: String, CaseIterable, Identifiable, Codable, Sendable {
  case performance = "Performance priority"
  case quality = "Quality priority"
  var id: String { rawValue }
}

/// Configurable per-track timeline height preset on Mac desktop (`Short` collapses to a slim 22pt title bar hiding filmstrip & waveforms; `Default` / `Tall` show filmstrip + embedded waveform).
enum MacTrackHeight: String, CaseIterable, Identifiable, Codable, Sendable {
  case short = "Short"
  case standard = "Default"
  case tall = "Tall"
  var id: String { rawValue }

  var mainClipHeight: CGFloat {
    switch self {
    case .short: return 22
    case .standard: return 68
    case .tall: return 96
    }
  }

  var mainBandHeight: CGFloat { mainClipHeight + 8 }

  var overlayClipHeight: CGFloat {
    switch self {
    case .short: return 22
    case .standard: return 48
    case .tall: return 80
    }
  }

  var overlayRowStep: CGFloat {
    switch self {
    case .short: return 26
    case .standard: return 50
    case .tall: return 84
    }
  }

  var audioBlockHeight: CGFloat {
    switch self {
    case .short: return 24
    case .standard: return 30
    case .tall: return 54
    }
  }

  var audioRowStep: CGFloat {
    switch self {
    case .short: return 28
    case .standard: return 34
    case .tall: return 58
    }
  }

  var showsFilmstrip: Bool { self != .short }
  var showsWaveform: Bool { self != .short }
}

/// Configurable per-track audio waveform height ratio inside video & overlay timeline clips (`30%`, `60%`, `100%`).
enum MacWaveformSize: String, CaseIterable, Identifiable, Codable, Sendable {
  case compact = "30%"
  case medium = "60%"
  case large = "100%"
  var id: String { rawValue }

  /// Legacy / default Main Track pixel strip height at `Default` track height (`16 / 24 / 54pt`).
  var stripHeight: CGFloat {
    switch self {
    case .compact: return 16
    case .medium: return 24
    case .large: return 54
    }
  }

  /// Whether filmstrip thumbnails remain visible for this waveform size and track height (`Short` and `100%` hide filmstrip).
  func showsFilmstrip(trackHeight: MacTrackHeight, isPhoto: Bool = false) -> Bool {
    guard trackHeight.showsFilmstrip else { return false }
    if isPhoto { return true }
    return self != .large
  }

  /// Resolves the waveform bar height for any clip height (`Main` or `Overlay`) and `MacTrackHeight`.
  /// Returns `0` when Track Height is `Short` and fills 100% of the body below the clip title header at `100%`.
  func barHeight(for clipHeight: CGFloat, trackHeight: MacTrackHeight, headerHeight: CGFloat = 14) -> CGFloat {
    guard trackHeight.showsWaveform else { return 0 }
    let bodyH = max(12, clipHeight - headerHeight)
    switch self {
    case .compact: return max(12, min(bodyH, (bodyH * 0.30).rounded()))
    case .medium: return max(18, min(bodyH, (bodyH * 0.54).rounded()))
    case .large: return bodyH
    }
  }
}

/// User-selectable background removal model / speed preset on Mac desktop.
enum MacCutoutModel: String, CaseIterable, Identifiable {
  case fast = "Fast (Person)"
  case balanced = "Balanced"
  case highQuality = "High Quality"
  case remoteHD = "HD (Remote)"
  var id: String { rawValue }

  static var availableCases: [MacCutoutModel] {
    EditorHostRuntime.config.supportsRemoteCutout
      ? [.fast, .balanced, .highQuality, .remoteHD]
      : [.fast, .balanced, .highQuality]
  }

  var displayTitle: String {
    self == .remoteHD ? EditorHostRuntime.config.remoteCutoutLabel : rawValue
  }

  var isRemoteHD: Bool { self == .remoteHD }

  var subtitle: String {
    switch self {
    case .fast: return "Fastest on-device hair matting (512px)"
    case .balanced: return "Smart hair matting, keeps mic & props (720px)"
    case .highQuality: return "Maximum-res hair matting (1280px)"
    case .remoteHD: return EditorHostRuntime.config.remoteCutoutDetail
    }
  }

  var coreQuality: CutoutQuality {
    switch self {
    case .fast: return .fast
    case .balanced, .remoteHD: return .balanced
    case .highQuality: return .highQuality
    }
  }
}

/// Persistent desktop Favorites store for Animations & Transitions (`★` filter in Inspector & Browser).
@MainActor @Observable
final class MacDesktopFavorites {
  static let shared = MacDesktopFavorites()

  private(set) var animations: Set<String> = []
  private(set) var transitions: Set<String> = []
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let animKey = "mac.favorites.animations"
  @ObservationIgnored private let transKey = "mac.favorites.transitions"
  @ObservationIgnored private let sharedTransKey = "timelineTransitionFavorites"

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    if let a = defaults.stringArray(forKey: animKey) { animations = Set(a) }
    var merged = Set(defaults.stringArray(forKey: transKey) ?? [])
    if let shared = defaults.string(forKey: sharedTransKey), !shared.isEmpty {
      merged.formUnion(KeptList(stored: shared).ids)
    }
    transitions = merged
    if !merged.isEmpty { persistTransitions() }
  }

  private func persistTransitions() {
    let sorted = Array(transitions).sorted()
    defaults.set(sorted, forKey: transKey)
    defaults.set(sorted.joined(separator: ","), forKey: sharedTransKey)
  }

  func isAnimationFavorite(_ id: String) -> Bool { animations.contains(id) }
  func toggleAnimation(_ id: String) {
    if animations.contains(id) { animations.remove(id) } else { animations.insert(id) }
    defaults.set(Array(animations).sorted(), forKey: animKey)
  }

  func isTransitionFavorite(_ kind: String) -> Bool {
    if let shared = defaults.string(forKey: sharedTransKey) {
      let set = Set(KeptList(stored: shared).ids)
      if set != transitions { transitions = set }
    }
    return transitions.contains(kind)
  }
  func toggleTransition(_ kind: String) {
    if let shared = defaults.string(forKey: sharedTransKey) {
      transitions = Set(KeptList(stored: shared).ids)
    }
    if transitions.contains(kind) { transitions.remove(kind) } else { transitions.insert(kind) }
    persistTransitions()
  }
}

/// User-placed ruler marker on the Mac desktop timeline (supports custom name & color swatch).
struct MacTimelineMarker: Identifiable, Equatable, Codable {
  static let defaultColorHex = "#56BECA"
  static let paletteHex: [String] = [
    "#56BECA", "#3B82F6", "#A855F7", "#EC4899",
    "#EF4444", "#F97316", "#EAB308", "#22C55E"
  ]

  let id: UUID
  var time: Double
  var label: String
  var colorHex: String

  init(id: UUID = UUID(), time: Double, label: String = "", colorHex: String = defaultColorHex) {
    self.id = id
    self.time = time
    self.label = label
    self.colorHex = colorHex
  }

  enum CodingKeys: String, CodingKey { case id, time, label, colorHex }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    id = try c.decode(UUID.self, forKey: .id)
    time = try c.decode(Double.self, forKey: .time)
    label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
    colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? Self.defaultColorHex
  }

  var swiftUIColor: Color { Self.swiftUIColor(for: colorHex) }

  static func swiftUIColor(for hexString: String) -> Color {
    let hex = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    guard hex.count == 6, let val = UInt64(hex, radix: 16) else { return MacTheme.accent }
    return Color(
      red: Double((val >> 16) & 0xFF) / 255.0,
      green: Double((val >> 8) & 0xFF) / 255.0,
      blue: Double(val & 0xFF) / 255.0
    )
  }
}

/// Cyan marker attached to a specific source clip moment (moves with the clip and acts as a magnetic snap target).
struct MacClipMarker: Identifiable, Equatable, Codable, Sendable {
  let id: UUID
  var clipID: String
  var sourceTime: Double
  var label: String

  init(id: UUID = UUID(), clipID: String, sourceTime: Double, label: String = "") {
    self.id = id
    self.clipID = clipID
    self.sourceTime = sourceTime
    self.label = label
  }
}

/// Non-destructive link group (`⌘G` / `⇧⌘G`, badged `Combo A`, `Combo B` on grouped clips so A/B cams & external audio move together).
struct MacClipGroup: Identifiable, Equatable, Codable, Sendable {
  enum MemberKind: String, Codable, Hashable, Sendable {
    case piece, clipOverlay, track
  }

  struct Member: Codable, Hashable, Sendable {
    var kind: MemberKind
    var clip: String
    /// Source-in time (seconds) rounded to milliseconds for persistence across app launches.
    var srcInMs: Int
    /// Timeline start time (seconds) rounded to milliseconds when grouped (tie-breaker for repeated takes).
    var fromMs: Int
    /// Ephemeral live item token (`Piece.token.id` / `ClipOverlayItem.token.id` / `Track.token.id`); omitted from Codable so `desktop-state.json` stays deterministic.
    var tokenID: UUID?

    private enum CodingKeys: String, CodingKey {
      case kind, clip, srcInMs, fromMs
    }

    init(kind: MemberKind, clip: String, srcIn: Double, from: Double, tokenID: UUID? = nil) {
      self.kind = kind
      self.clip = clip
      self.srcInMs = Int((srcIn * 1000).rounded())
      self.fromMs = Int((from * 1000).rounded())
      self.tokenID = tokenID
    }
  }

  let id: UUID
  var name: String
  var members: [Member]

  init(id: UUID = UUID(), name: String, members: [Member]) {
    self.id = id
    self.name = name
    self.members = members
  }

  static func nextName(existing: [MacClipGroup]) -> String {
    let used = Set(existing.map(\.name))
    let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
    for ch in letters {
      let candidate = "Combo \(ch)"
      if !used.contains(candidate) { return candidate }
    }
    var idx = 1
    while used.contains("Combo \(idx)") { idx += 1 }
    return "Combo \(idx)"
  }

  /// Refreshes live group members' `(srcInMs, fromMs, tokenID)` against `cut`, pruning deleted members without hijacking unrelated clips.
  /// When `m.tokenID != nil` (live editing), matches strictly by exact `token.id` so a deleted member never falls back to another clip.
  /// When `m.tokenID == nil` (`rebindAfterLoad`), matches unclaimed `(clip, srcInMs, fromMs)` within proximity bounds.
  static func refreshAll(_ groups: [MacClipGroup], in cut: TimelineCut) -> [MacClipGroup] {
    let starts = cut.starts
    return groups.compactMap { g in
      var usedPieces = Set<Int>()
      var usedOverlays = Set<Int>()
      var usedTracks = Set<Int>()
      let updated: [Member] = g.members.compactMap { m in
        switch m.kind {
        case .piece:
          let hit: Int?
          if let tid = m.tokenID {
            hit = cut.pieces.indices.first { !usedPieces.contains($0) && !cut.pieces[$0].isGap && cut.pieces[$0].token.id == tid }
          } else {
            hit = cut.pieces.indices.filter {
              !usedPieces.contains($0) && !cut.pieces[$0].isGap && cut.pieces[$0].clip == m.clip
                && abs(Int((cut.pieces[$0].a * 1000).rounded()) - m.srcInMs) <= 80
                && abs(Int((starts[$0] * 1000).rounded()) - m.fromMs) <= 2000
            }.min { abs(Int((starts[$0] * 1000).rounded()) - m.fromMs) < abs(Int((starts[$1] * 1000).rounded()) - m.fromMs) }
          }
          guard let i = hit, starts.indices.contains(i) else { return nil }
          usedPieces.insert(i)
          return Member(kind: .piece, clip: cut.pieces[i].clip, srcIn: cut.pieces[i].a, from: starts[i], tokenID: cut.pieces[i].token.id)
        case .clipOverlay:
          let hit: Int?
          if let tid = m.tokenID {
            hit = cut.clipOverlays.indices.first { !usedOverlays.contains($0) && cut.clipOverlays[$0].token.id == tid }
          } else {
            hit = cut.clipOverlays.indices.filter {
              !usedOverlays.contains($0) && cut.clipOverlays[$0].clip == m.clip
                && abs(Int((cut.clipOverlays[$0].a * 1000).rounded()) - m.srcInMs) <= 80
                && abs(Int((cut.clipOverlays[$0].from * 1000).rounded()) - m.fromMs) <= 2000
            }.min { abs(Int((cut.clipOverlays[$0].from * 1000).rounded()) - m.fromMs) < abs(Int((cut.clipOverlays[$1].from * 1000).rounded()) - m.fromMs) }
          }
          guard let j = hit else { return nil }
          usedOverlays.insert(j)
          return Member(kind: .clipOverlay, clip: cut.clipOverlays[j].clip, srcIn: cut.clipOverlays[j].a, from: cut.clipOverlays[j].from, tokenID: cut.clipOverlays[j].token.id)
        case .track:
          let hit: Int?
          if let tid = m.tokenID {
            hit = cut.tracks.indices.first { !usedTracks.contains($0) && cut.tracks[$0].token.id == tid }
          } else {
            hit = cut.tracks.indices.filter {
              !usedTracks.contains($0) && cut.tracks[$0].clip == m.clip
                && abs(Int((cut.tracks[$0].srcIn * 1000).rounded()) - m.srcInMs) <= 80
                && abs(Int((cut.tracks[$0].from * 1000).rounded()) - m.fromMs) <= 2000
            }.min { abs(Int((cut.tracks[$0].from * 1000).rounded()) - m.fromMs) < abs(Int((cut.tracks[$1].from * 1000).rounded()) - m.fromMs) }
          }
          guard let j = hit else { return nil }
          usedTracks.insert(j)
          return Member(kind: .track, clip: cut.tracks[j].clip, srcIn: cut.tracks[j].srcIn, from: cut.tracks[j].from, tokenID: cut.tracks[j].token.id)
        }
      }
      guard updated.count >= 2 else { return nil }
      return MacClipGroup(id: g.id, name: g.name, members: updated)
    }
  }

  /// Rebinds persisted `(clip, srcInMs, fromMs)` members to fresh in-memory `token.id`s after loading `edit.json` or restoring an edit snapshot.
  static func rebindAfterLoad(_ groups: [MacClipGroup], in cut: TimelineCut) -> [MacClipGroup] {
    let cleared = groups.map { g in
      MacClipGroup(id: g.id, name: g.name, members: g.members.map {
        var copy = $0; copy.tokenID = nil; return copy
      })
    }
    return refreshAll(cleared, in: cut)
  }
}

/// Persistent per-project Mac desktop session sidecar (`desktop-state.json` in `store.dir`).
/// Keeps ruler markers, per-row Hide/Lock states, linkage/magnet toggles, and custom vertical `laneRow`
/// stacking across editor close/reopen without altering `edit.json` or invalidating renders.
struct MacDesktopSessionState: Codable, Equatable, Sendable {
  struct RowBinding: Codable, Equatable, Sendable {
    var fingerprint: String
    var index: Int
    var row: Int
  }

  var version: Int = 1
  var markers: [MacTimelineMarker] = []
  var lockedLanes: [MacLaneKind] = []
  var hiddenLanes: [MacLaneKind] = []
  var lockedRows: [MacTrackRowID] = []
  var hiddenRows: [MacTrackRowID] = []
  var linkageEnabled: Bool = true
  var mainTrackMagnet: Bool = true
  var textRows: [RowBinding] = []
  var trackRows: [RowBinding] = []
  var overlayRows: [RowBinding] = []
  var compounds: [TimelineCut.CompoundClip] = []
  var inPoint: Double? = nil
  var outPoint: Double? = nil
  var mediaFolders: [String: String] = [:]
  var emptyMediaFolders: [String] = []
  var clipMarkers: [MacClipMarker] = []
  var clipGroups: [MacClipGroup] = []
  var mainTrackHeight: MacTrackHeight? = nil
  var mainWaveformSize: MacWaveformSize? = nil
  var overlayTrackHeights: [Int: MacTrackHeight] = [:]
  var overlayWaveformSizes: [Int: MacWaveformSize] = [:]
  /// Proxy preview choice for this project; nil in older sidecars, which stay on Quality.
  var previewQuality: MacPreviewQuality? = nil
  /// The overlay and audio rows muted on their headers: the edit keeps their sounds muted, this which rows are, so
  /// what's put on one later is muted too. Empty in older sidecars.
  var mutedRows: [MacTrackRowID] = []

  init(
    version: Int = 1,
    markers: [MacTimelineMarker] = [],
    lockedLanes: [MacLaneKind] = [],
    hiddenLanes: [MacLaneKind] = [],
    lockedRows: [MacTrackRowID] = [],
    hiddenRows: [MacTrackRowID] = [],
    linkageEnabled: Bool = true,
    mainTrackMagnet: Bool = true,
    textRows: [RowBinding] = [],
    trackRows: [RowBinding] = [],
    overlayRows: [RowBinding] = [],
    compounds: [TimelineCut.CompoundClip] = [],
    inPoint: Double? = nil,
    outPoint: Double? = nil,
    mediaFolders: [String: String] = [:],
    emptyMediaFolders: [String] = [],
    clipMarkers: [MacClipMarker] = [],
    clipGroups: [MacClipGroup] = [],
    mainTrackHeight: MacTrackHeight? = nil,
    mainWaveformSize: MacWaveformSize? = nil,
    overlayTrackHeights: [Int: MacTrackHeight] = [:],
    overlayWaveformSizes: [Int: MacWaveformSize] = [:],
    previewQuality: MacPreviewQuality? = nil,
    mutedRows: [MacTrackRowID] = []
  ) {
    self.version = version
    self.markers = markers
    self.lockedLanes = lockedLanes
    self.hiddenLanes = hiddenLanes
    self.lockedRows = lockedRows
    self.hiddenRows = hiddenRows
    self.linkageEnabled = linkageEnabled
    self.mainTrackMagnet = mainTrackMagnet
    self.textRows = textRows
    self.trackRows = trackRows
    self.overlayRows = overlayRows
    self.compounds = compounds
    self.inPoint = inPoint
    self.outPoint = outPoint
    self.mediaFolders = mediaFolders
    self.emptyMediaFolders = emptyMediaFolders
    self.clipMarkers = clipMarkers
    self.clipGroups = clipGroups
    self.mainTrackHeight = mainTrackHeight
    self.mainWaveformSize = mainWaveformSize
    self.overlayTrackHeights = overlayTrackHeights
    self.overlayWaveformSizes = overlayWaveformSizes
    self.previewQuality = previewQuality
    self.mutedRows = mutedRows
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
    markers = try c.decodeIfPresent([MacTimelineMarker].self, forKey: .markers) ?? []
    lockedLanes = try c.decodeIfPresent([MacLaneKind].self, forKey: .lockedLanes) ?? []
    hiddenLanes = try c.decodeIfPresent([MacLaneKind].self, forKey: .hiddenLanes) ?? []
    lockedRows = try c.decodeIfPresent([MacTrackRowID].self, forKey: .lockedRows) ?? []
    hiddenRows = try c.decodeIfPresent([MacTrackRowID].self, forKey: .hiddenRows) ?? []
    linkageEnabled = try c.decodeIfPresent(Bool.self, forKey: .linkageEnabled) ?? true
    mainTrackMagnet = try c.decodeIfPresent(Bool.self, forKey: .mainTrackMagnet) ?? true
    textRows = try c.decodeIfPresent([RowBinding].self, forKey: .textRows) ?? []
    trackRows = try c.decodeIfPresent([RowBinding].self, forKey: .trackRows) ?? []
    overlayRows = try c.decodeIfPresent([RowBinding].self, forKey: .overlayRows) ?? []
    compounds = try c.decodeIfPresent([TimelineCut.CompoundClip].self, forKey: .compounds) ?? []
    inPoint = try c.decodeIfPresent(Double.self, forKey: .inPoint)
    outPoint = try c.decodeIfPresent(Double.self, forKey: .outPoint)
    mediaFolders = try c.decodeIfPresent([String: String].self, forKey: .mediaFolders) ?? [:]
    emptyMediaFolders = try c.decodeIfPresent([String].self, forKey: .emptyMediaFolders) ?? []
    clipMarkers = try c.decodeIfPresent([MacClipMarker].self, forKey: .clipMarkers) ?? []
    clipGroups = try c.decodeIfPresent([MacClipGroup].self, forKey: .clipGroups) ?? []
    mainTrackHeight = try c.decodeIfPresent(MacTrackHeight.self, forKey: .mainTrackHeight)
    mainWaveformSize = try c.decodeIfPresent(MacWaveformSize.self, forKey: .mainWaveformSize)
    overlayTrackHeights = try c.decodeIfPresent([Int: MacTrackHeight].self, forKey: .overlayTrackHeights) ?? [:]
    overlayWaveformSizes = try c.decodeIfPresent([Int: MacWaveformSize].self, forKey: .overlayWaveformSizes) ?? [:]
    // try?: a value this build does not know must not make the whole sidecar fail to load.
    previewQuality = try? c.decodeIfPresent(MacPreviewQuality.self, forKey: .previewQuality)
    mutedRows = (try? c.decodeIfPresent([MacTrackRowID].self, forKey: .mutedRows)) ?? []
  }

  private static let queue = DispatchQueue(label: "com.vidagent.desktop-session", qos: .utility)
  static func fileURL(in dir: URL) -> URL { dir.appendingPathComponent("desktop-state.json") }

  static func load(from dir: URL) -> MacDesktopSessionState? {
    let url = fileURL(in: dir)
    return queue.sync {
      guard let data = try? Data(contentsOf: url) else { return nil }
      return try? JSONDecoder().decode(MacDesktopSessionState.self, from: data)
    }
  }

  static func save(_ state: MacDesktopSessionState, to dir: URL) {
    let url = fileURL(in: dir)
    queue.async {
      guard let data = try? JSONEncoder().encode(state) else { return }
      try? data.write(to: url, options: .atomic)
    }
  }

  /// Updates only the project's media folders in `desktop-state.json`, preserving every other editor session field.
  static func updateMediaFolders(in dir: URL, mediaFolders: [String: String], emptyMediaFolders: [String]) {
    let url = fileURL(in: dir)
    queue.async {
      var state = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(MacDesktopSessionState.self, from: $0) }
        ?? MacDesktopSessionState()
      state.mediaFolders = mediaFolders
      state.emptyMediaFolders = emptyMediaFolders
      guard let data = try? JSONEncoder().encode(state) else { return }
      try? data.write(to: url, options: .atomic)
    }
  }

  /// Synchronous variant used by AI tools so an immediate subsequent read/bundle always observes the written folders.
  static func updateMediaFoldersSync(in dir: URL, mediaFolders: [String: String], emptyMediaFolders: [String]) {
    let url = fileURL(in: dir)
    queue.sync {
      var state = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(MacDesktopSessionState.self, from: $0) }
        ?? MacDesktopSessionState()
      state.mediaFolders = mediaFolders
      state.emptyMediaFolders = emptyMediaFolders
      guard let data = try? JSONEncoder().encode(state) else { return }
      try? data.write(to: url, options: .atomic)
    }
  }

  @MainActor
  static func capture(desktop: MacEditorState, cut: TimelineCut) -> MacDesktopSessionState {
    let textBindings: [RowBinding] = cut.texts.enumerated().compactMap { i, t in
      guard t.laneRow.value > 0 else { return nil }
      return RowBinding(fingerprint: TimelineCut.textRowFingerprint(t), index: i, row: t.laneRow.value)
    }
    let trackBindings: [RowBinding] = cut.tracks.enumerated().compactMap { i, t in
      guard t.laneRow.value > 0 else { return nil }
      return RowBinding(fingerprint: TimelineCut.trackRowFingerprint(t), index: i, row: t.laneRow.value)
    }
    let overlayBindings: [RowBinding] = cut.clipOverlays.enumerated().compactMap { i, o in
      guard o.laneRow.value > 0 else { return nil }
      return RowBinding(fingerprint: TimelineCut.overlayRowFingerprint(o), index: i, row: o.laneRow.value)
    }
    let refreshedCompounds = desktop.compounds.compactMap { comp -> TimelineCut.CompoundClip? in
      let fresh = cut.refreshCompound(comp)
      return cut.resolveCompound(fresh).isEmpty ? nil : fresh
    }
    return MacDesktopSessionState(
      markers: desktop.markers,
      lockedLanes: Array(desktop.lockedLanes),
      hiddenLanes: Array(desktop.hiddenLanes),
      lockedRows: Array(desktop.lockedRows),
      hiddenRows: Array(desktop.hiddenRows),
      linkageEnabled: desktop.linkageEnabled,
      mainTrackMagnet: desktop.mainTrackMagnet,
      textRows: textBindings,
      trackRows: trackBindings,
      overlayRows: overlayBindings,
      compounds: refreshedCompounds,
      // Transient In/Out marks stay session-local so a stray `I`/`O` keypress never lingers across sessions.
      inPoint: nil,
      outPoint: nil,
      mediaFolders: desktop.mediaFolders,
      emptyMediaFolders: desktop.emptyMediaFolders,
      clipMarkers: desktop.clipMarkers,
      clipGroups: MacClipGroup.refreshAll(desktop.clipGroups, in: cut),
      mainTrackHeight: desktop.trackHeight,
      mainWaveformSize: desktop.waveformSize,
      overlayTrackHeights: desktop.overlayTrackHeights,
      overlayWaveformSizes: desktop.overlayWaveformSizes,
      previewQuality: desktop.previewQuality,
      mutedRows: (0..<TimelineStrip.clipOverlayRowsShown).filter { cut.clipOverlayRowMuted($0, shown: TimelineStrip.clipOverlayRowsShown) }
        .map { MacTrackRowID(kind: .overlay, row: $0) }
        + (0..<DesktopTrackLayout.maxCompactRows).filter { cut.trackRowMuted($0, shown: DesktopTrackLayout.maxCompactRows) }
        .map { MacTrackRowID(kind: .audio, row: $0) }
    )
  }

  /// Applies saved row bindings using a deterministic 3-pass match so stacked duplicate-fingerprint items
  /// keep their exact indices and fallback matching never steals an index owned by a later exact match:
  func applyLaneRows(to cut: inout TimelineCut) {
    func apply<T>(_ bindings: [RowBinding], count: Int, item: (Int) -> T, fp: (T) -> String, assign: (Int, Int) -> Void) {
      let valid = bindings.filter { $0.row >= 0 }
      var usedIndices = Set<Int>()
      var matchedBindings = Set<Int>()

      for (bi, b) in valid.enumerated() where b.index >= 0 && b.index < count && !usedIndices.contains(b.index) {
        if fp(item(b.index)) == b.fingerprint {
          assign(b.index, b.row)
          usedIndices.insert(b.index)
          matchedBindings.insert(bi)
        }
      }
      for (bi, b) in valid.enumerated() where !matchedBindings.contains(bi) {
        if let hit = (0..<count).first(where: { !usedIndices.contains($0) && fp(item($0)) == b.fingerprint }) {
          assign(hit, b.row)
          usedIndices.insert(hit)
          matchedBindings.insert(bi)
        }
      }
      for (bi, b) in valid.enumerated() where !matchedBindings.contains(bi) {
        if b.index >= 0 && b.index < count && !usedIndices.contains(b.index) {
          assign(b.index, b.row)
          usedIndices.insert(b.index)
          matchedBindings.insert(bi)
        }
      }
    }

    apply(textRows, count: cut.texts.count, item: { cut.texts[$0] }, fp: TimelineCut.textRowFingerprint) { cut.setTextLaneRow($0, to: $1) }
    apply(trackRows, count: cut.tracks.count, item: { cut.tracks[$0] }, fp: TimelineCut.trackRowFingerprint) { cut.setTrackLaneRow($0, to: $1) }
    apply(overlayRows, count: cut.clipOverlays.count, item: { cut.clipOverlays[$0] }, fp: TimelineCut.overlayRowFingerprint) { cut.setClipOverlayLaneRow($0, to: $1) }
  }
}

/// Desktop editor layout & interaction state (pane sizes persisted in UserDefaults).
@MainActor @Observable
final class MacEditorState {
  /// Default pane widths balanced so a 1280pt Mac launch gives the center Player ~576pt (all 5 Player tools visible!).
  static let defaultBrowserWidth: CGFloat = 332
  static let defaultInspectorWidth: CGFloat = 330
  static let defaultTimelineHeight: CGFloat = 280

  var browserWidth: CGFloat
  var inspectorWidth: CGFloat
  var timelineHeight: CGFloat
  var browserCollapsed = false
  var inspectorCollapsed = false
  /// Per-editor source preview player & asset cache so two open Mac editor windows never hijack each other's preview.
  @ObservationIgnored let sourcePreviewPool = MacSourcePreviewPool()

  func persistPaneSizes() {
    UserDefaults.standard.set(Double(browserWidth), forKey: "macEditor.browserWidth")
    UserDefaults.standard.set(Double(inspectorWidth), forKey: "macEditor.inspectorWidth")
    UserDefaults.standard.set(Double(timelineHeight), forKey: "macEditor.timelineHeight")
    UserDefaults.standard.set(aiChatDocked, forKey: "macEditor.aiChatDocked")
    UserDefaults.standard.set(Double(aiChatWidth), forKey: "macEditor.aiChatWidth")
    UserDefaults.standard.set(Double(aiFloatWidth), forKey: "macEditor.aiFloatWidth")
  }

  var browserTab: MacBrowserTab = .media
  var inspectorSection: MacInspectorSection = .video
  var videoSubTab: MacVideoSubTab = .basic
  var audioSubTab: MacAudioSubTab = .basic
  var speedSubTab: MacSpeedSubTab = .standard
  var animSubTab: MacAnimSubTab = .enter
  var adjustSubTab: MacAdjustSubTab = .basic
  var trackSubTab: MacTrackSubTab = .basic
  var textTopTab: MacTextTopTab = .text
  var textSubTab: MacTextSubTab = .basic
  var textAnimSlot: MacAnimSlot = .enter
  var stickerSubTab: MacStickerSubTab = .basic
  var stickerAnimSlot: MacAnimSlot = .enter
  var captionTopTab: MacCaptionTopTab = .text
  var captionApplyAll = true
  var focusTextInputCounter: Int = 0
  var pendingFocusTextInput = false

  func requestTextInputFocus() {
    pendingFocusTextInput = true
    focusTextInputCounter += 1
  }
  /// An effect was just put on a clip: the inspector goes to Video › Basic, where its sliders are, and brings them
  /// into view (MacDesktopInspector.scrollToOwnEffect), as a filter dropped on a clip opens Adjust › Filter.
  var ownEffectRevealCounter = 0
  var pendingOwnEffectReveal = false
  func revealOwnEffectControls() {
    inspectorSection = .video
    videoSubTab = .basic
    inspectorCollapsed = false
    pendingOwnEffectReveal = true
    ownEffectRevealCounter += 1
  }
  var tool: MacTimelineTool = .select
  var previewZoom: MacPreviewZoom = .fit
  var mainTrackMagnet = true
  /// Main Track Linkage: when ON, Main Track trims, moves, and deletes carry attached upper layers & SFX along with their clip.
  var linkageEnabled = true
  /// Preview Axis (hover-skimming timeline updates the Player in real time): ON by default on desktop.
  var skimEnabled = true
  var mediaAudioSkim: Bool = UserDefaults.standard.bool(forKey: "mac.mediaAudioSkim") {
    didSet { UserDefaults.standard.set(mediaAudioSkim, forKey: "mac.mediaAudioSkim") }
  }
  var skimTime: Double?
  var skimReturnTime: Double?
  /// Media Browser clip currently pinned/previewed in the center Player before adding to timeline.
  var previewingSourceClip: ImportedClip? = nil
  /// Transient Media Browser clip currently being hover-scrubbed (returns cleanly to pinned clip or timeline on hover exit).
  var hoverPreviewClip: ImportedClip? = nil
  /// Live 0.01s hover-scrub timestamp pushed from Media Bin card hover to the center Source Player.
  var hoverPreviewSeekTime: Double? = nil
  /// Live seek timestamp pushed from Media Bin hover-scrub or In/Out range handle dragging to the center Source Player.
  var sourcePreviewSeekTime: Double? = nil
  /// Active source clip In–Out sub-clip range chosen directly on a Media Bin card (`inTime...outTime`).
  var sourcePreviewRange: ClosedRange<Double>? = nil
  /// Timestamp of the last autosave shown in the top chrome bar (`Auto saved: HH:mm:ss`).
  var lastAutoSavedAt: Date = Date()
  /// The workspace layout preset the panes are at now: none once a divider was moved or a pane hidden.
  var activeLayoutPreset: MacLayoutPreset? {
    guard !browserCollapsed, !inspectorCollapsed else { return nil }
    return MacLayoutPreset.allCases.first { preset in
      let s = preset.paneSizes
      let browserFits = abs(browserWidth - s.browser) < 0.5
      let inspectorFits = abs(inspectorWidth - s.inspector) < 0.5
      let timelineFits = abs(timelineHeight - s.timeline) < 0.5
      return browserFits && inspectorFits && timelineFits
    }
  }
  /// Optional source Finder folder tag per imported clip ID (populated when dragging folders or grouping in Media Bin).
  var mediaFolders: [String: String] = [:]
  /// Media Bin folders that exist whether or not a clip is tagged with them: one made empty (new folder, rename, open,
  /// import), or one whose last clip was taken out. A folder goes only when it is deleted.
  var emptyMediaFolders: [String] = []
  /// Media Bin display mode (Grid vs List mini-timelines, persisted via UserDefaults).
  var mediaViewMode: MacMediaViewMode = UserDefaults.standard.string(forKey: "mac.mediaViewMode").flatMap(MacMediaViewMode.init(rawValue:)) ?? .grid {
    didSet { UserDefaults.standard.set(mediaViewMode.rawValue, forKey: "mac.mediaViewMode") }
  }
  /// Media Bin sort order (persisted via UserDefaults).
  var mediaSort: MacMediaSort = UserDefaults.standard.string(forKey: "mac.mediaSort").flatMap(MacMediaSort.init(rawValue:)) ?? .dateAdded {
    didSet { UserDefaults.standard.set(mediaSort.rawValue, forKey: "mac.mediaSort") }
  }
  /// Default duration (seconds) when adding photos on desktop (persisted via UserDefaults).
  var defaultImageDuration: Double = {
    let v = UserDefaults.standard.double(forKey: "mac.defaultImageDuration")
    return v >= 0.5 && v <= 60 ? v : 3.0
  }() {
    didSet { UserDefaults.standard.set(defaultImageDuration, forKey: "mac.defaultImageDuration") }
  }
  /// Preferred target loudness in LUFS for Normalize Loudness (persisted via UserDefaults).
  var targetLoudnessLUFS: Double = {
    let v = UserDefaults.standard.double(forKey: "mac.targetLoudnessLUFS")
    return v <= -8 && v >= -30 ? v : -14.0
  }() {
    didSet { UserDefaults.standard.set(targetLoudnessLUFS, forKey: "mac.targetLoudnessLUFS") }
  }
  /// Whether to play a notification sound when export finishes (default OFF).
  var exportCompleteSound: Bool = UserDefaults.standard.bool(forKey: "mac.exportCompleteSound") {
    didSet { UserDefaults.standard.set(exportCompleteSound, forKey: "mac.exportCompleteSound") }
  }
  /// Timeline track height preset (persisted via UserDefaults; defaults to `Default`).
  var trackHeight: MacTrackHeight = UserDefaults.standard.string(forKey: "mac.trackHeight").flatMap(MacTrackHeight.init(rawValue:)) ?? .standard {
    didSet { UserDefaults.standard.set(trackHeight.rawValue, forKey: "mac.trackHeight") }
  }
  /// Audio waveform strip height ratio inside Main & Overlay video clips (persisted via UserDefaults; defaults to 60%).
  var waveformSize: MacWaveformSize = {
    guard let raw = UserDefaults.standard.string(forKey: "mac.waveformSize") else { return .medium }
    if let exact = MacWaveformSize(rawValue: raw) { return exact }
    switch raw {
    case "Compact (25%)": return .compact
    case "Large (65%)": return .large
    default: return .medium
    }
  }() {
    didSet { UserDefaults.standard.set(waveformSize.rawValue, forKey: "mac.waveformSize") }
  }
  /// Preferred background removal model / speed preset (persisted via UserDefaults; defaults to Balanced).
  var cutoutModel: MacCutoutModel = UserDefaults.standard.string(forKey: "mac.cutoutModel").flatMap(MacCutoutModel.init(rawValue:)) ?? .balanced {
    didSet {
      UserDefaults.standard.set(cutoutModel.rawValue, forKey: "mac.cutoutModel")
      CutoutJobs.shared.preferredQuality = cutoutModel.coreQuality
      if !cutoutModel.isRemoteHD {
        EditorHostRuntime.shared.warmUpCutoutModels()
      }
    }
  }
  /// Per-overlay-row independent Track Height presets (`row 0 = V2`, `row 1 = V3`, …).
  var overlayTrackHeights: [Int: MacTrackHeight] = [:]
  /// Per-overlay-row independent Audio Waveform Size presets (`row 0 = V2`, `row 1 = V3`, …).
  var overlayWaveformSizes: [Int: MacWaveformSize] = [:]
  /// Standalone audio track height preset (`Short / Default / Tall`, persisted via UserDefaults).
  var audioTrackHeight: MacTrackHeight = UserDefaults.standard.string(forKey: "mac.audioTrackHeight").flatMap(MacTrackHeight.init(rawValue:)) ?? .standard {
    didSet { UserDefaults.standard.set(audioTrackHeight.rawValue, forKey: "mac.audioTrackHeight") }
  }
  /// Active inline desktop Custom removal brush session state (drives `BrushCanvas` + `KeptTint` on Player).
  var customRemovalActive = false {
    didSet {
      if customRemovalActive && !oldValue {
        EditorHostRuntime.shared.warmUpCutoutModels()
      }
    }
  }
  var customRemovalTool: CustomRemovalControls.Tool = .quick
  var customRemovalBrushSize: Double = 0.1
  var customRemovalTintShown = true

  func trackHeight(forOverlayRow row: Int) -> MacTrackHeight {
    overlayTrackHeights[row] ?? .standard
  }

  func waveformSize(forOverlayRow row: Int) -> MacWaveformSize {
    overlayWaveformSizes[row] ?? .medium
  }
  /// Currently open Media Bin folder name (nil when viewing root `All`), so Finder drops & `+ Import` land inside it.
  var activeMediaFolder: String? = nil
  /// The Media panel's picked items (⌘- or ⇧-click, the bar's "n selected"), in the bin's order, and the part of each
  /// kept with its preview's trim: what Edit Pilot's "the media I selected" means (its add_media tool, `selected`).
  var pickedMedia: [String] = []
  var pickedMediaTrims: [String: ClosedRange<Double>] = [:]
  /// Incremented when `⌫` is pressed while Media Bin items are selected and no timeline item is selected.
  var mediaBinDeleteNonce: Int = 0

  /// Vertical 50/50 split workspace (full-height Preview left, Browser/Inspector + Timeline right).
  var verticalSplitMode: Bool = UserDefaults.standard.bool(forKey: "macEditor.verticalSplitMode") {
    didSet { UserDefaults.standard.set(verticalSplitMode, forKey: "macEditor.verticalSplitMode") }
  }
  /// Left Preview pane width ratio in Vertical 50/50 split (clamped 0.34...0.56).
  var verticalSplitPreviewWidth: CGFloat = {
    let v = UserDefaults.standard.double(forKey: "macEditor.verticalSplitPreviewWidth")
    return v >= 320 ? CGFloat(v) : 480
  }()
  /// Active upper tab on the right side of Vertical 50/50 split (Browser vs Inspector).
  enum VerticalRightTab: String, CaseIterable { case browser = "Media & Tools", inspector = "Inspector" }
  var verticalRightTab: VerticalRightTab = .inspector

  /// Applies a workspace layout preset and persists pane proportions.
  func applyLayoutPreset(_ preset: MacLayoutPreset) {
    verticalSplitMode = false
    let sizes = preset.paneSizes
    browserCollapsed = false; inspectorCollapsed = false
    browserWidth = sizes.browser
    inspectorWidth = sizes.inspector
    timelineHeight = sizes.timeline
    persistPaneSizes()
  }
  var showMeters = false
  var showSafeZones = false
  var showScopes = false
  var scopeMode: MacScopeMode = .oscilloscope
  var previewQuality: MacPreviewQuality = .quality
  var inPoint: Double? = nil
  var outPoint: Double? = nil
  var showShortcuts = false
  var showExportDialog = false
  var showProjectSettings = false
  var showPasteAttributes = false
  var editingMarkerID: UUID? = nil
  var autoDuckSheetTrack: Int? = nil
  var autoDuckOptions = TimelineCut.AutoDuckOptions()
  var compounds: [TimelineCut.CompoundClip] = []
  var renamingCompoundID: UUID? = nil
  var didRestoreSession = false
  var showAIChat = false
  /// True while the desktop window is wide enough (`>= 1180pt`) to dock the AI drawer beside Details instead of inside it.
  var wideEnoughForAIChat = true
  var aiChatDocked: Bool = {
    if UserDefaults.standard.object(forKey: "macEditor.aiChatDocked") == nil { return true }
    return UserDefaults.standard.bool(forKey: "macEditor.aiChatDocked")
  }()
  /// True when the user popped AI Edit out into its own separate macOS window (`MacAIEditWindow`).
  var aiChatPoppedOut = false
  static let defaultAIChatWidth: CGFloat = 360
  static let defaultAIFloatWidth: CGFloat = 380
  /// The Edit Pilot's width, docked and floating (dragged by its left edge; double-click resets).
  var aiChatWidth: CGFloat = {
    let v = UserDefaults.standard.double(forKey: "macEditor.aiChatWidth")
    return v >= 240 ? CGFloat(v) : MacEditorState.defaultAIChatWidth
  }()
  var aiFloatWidth: CGFloat = {
    let v = UserDefaults.standard.double(forKey: "macEditor.aiFloatWidth")
    return v >= 240 ? CGFloat(v) : MacEditorState.defaultAIFloatWidth
  }()
  /// Set by ⌘L (Timeline › Ask Edit Pilot): the Edit Pilot puts the keyboard in its message box once it's on screen.
  var editPilotWantsFocus = false
  /// Counts Edit Pilot's Watch it presses: the editor plays the video from the start in Full Screen Preview on each one.
  var watchItRequests = 0

  /// The docked Edit Pilot's width in a window `windowWidth` wide: 280pt up to 760pt, leaving the editor at least 860pt.
  static func clampAIChat(_ proposed: CGFloat, windowWidth: CGFloat) -> CGFloat {
    let hi = max(280, min(760, windowWidth - MacTheme.outerPad * 2 - MacTheme.gutter - 860))
    return min(hi, max(280, proposed))
  }

  /// The floating Edit Pilot's width: 280pt up to 720pt, never wider than the window less 32pt.
  static func clampAIFloat(_ proposed: CGFloat, windowWidth: CGFloat) -> CGFloat {
    let hi = max(280, min(720, windowWidth - 32))
    return min(hi, max(min(280, hi), proposed))
  }
  /// Floating Voiceover Recorder HUD anchored below the Player stage on Mac Desktop.
  var showVoiceoverHUD = false
  var showVoiceoverTeleprompter = false
  var muteProjectWhileRecording = true
  var voiceoverEchoReduction = true
  var voiceoverInputGain: Double = 1.0
  var voiceoverAutoEnhance = false
  var voiceoverPreferredInputUID: String? = nil
  var shuttleRate: Double = 0
  var markers: [MacTimelineMarker] = []
  /// Source-attached cyan clip markers (`M` on selected clip — move with the clip and snap magnetically).
  var clipMarkers: [MacClipMarker] = []
  /// Non-destructive link groups (`⌘G` / `⇧⌘G`, shown as `Combo A` / `Combo B` on grouped clips).
  var clipGroups: [MacClipGroup] = []
  /// Active Sticker Motion Tracking box & options.
  var motionTrack = MacMotionTrackConfig()
  /// Pending Drag-to-Replace Clip confirmation dialog.
  var pendingReplaceClip: MacPendingReplaceClip? = nil

  /// Adds or removes a clip-attached cyan marker at `sourceTime` on `clipID`. Returns true if added.
  @discardableResult
  func toggleClipMarker(clipID: String, sourceTime: Double) -> Bool {
    let r = Self.toggled(clipMarkers, clipID: clipID, sourceTime: sourceTime)
    clipMarkers = r.list
    return r.added
  }
  /// `list` with the marker at `sourceTime` on `clipID` taken off when one is there, else added: the toggle on a copy,
  /// so the editor can make it one undo step (TimelineEditorModel.setClipMarkers).
  nonisolated static func toggled(_ list: [MacClipMarker], clipID: String, sourceTime: Double) -> (list: [MacClipMarker], added: Bool) {
    let s = clipMarkerTime(sourceTime)
    var next = list
    if let hit = next.firstIndex(where: { $0.clipID == clipID && abs($0.sourceTime - s) < 0.08 }) {
      next.remove(at: hit)
      return (next, false)
    }
    next.append(MacClipMarker(clipID: clipID, sourceTime: s))
    next.sort { $0.sourceTime < $1.sourceTime }
    return (next, true)
  }
  /// A clip marker's source time on a whole millisecond, as a trim rounds a clip's start: stored finer, a marker could
  /// fall just outside the clip trimmed onto it and vanish.
  nonisolated static func clipMarkerTime(_ sourceTime: Double) -> Double {
    (max(0, sourceTime) * 1000).rounded() / 1000
  }

  /// Marquee box multi-select indices on the desktop timeline.
  var marqueePieces: Set<Int> = []
  var marqueeTracks: Set<Int> = []
  var marqueeTexts: Set<Int> = []
  var marqueeClipOverlays: Set<Int> = []
  var marqueeOverlays: Set<Int> = []
  var marqueeTotalCount: Int {
    marqueePieces.count + marqueeTracks.count + marqueeTexts.count + marqueeClipOverlays.count + marqueeOverlays.count
  }
  var marqueeHasMovableLayers: Bool {
    !marqueeTracks.isEmpty || !marqueeTexts.isEmpty || !marqueeClipOverlays.isEmpty || !marqueeOverlays.isEmpty
      || (!mainTrackMagnet && !marqueePieces.isEmpty)        // (with the magnet off, main clips slide too)
  }
  func clearMarquee() {
    marqueePieces = []; marqueeTracks = []; marqueeTexts = []
    marqueeClipOverlays = []; marqueeOverlays = []
  }

  var lockedLanes: Set<MacLaneKind> = []
  var hiddenLanes: Set<MacLaneKind> = []
  /// Per-row Lock & Hide controls for individual desktop track rows (V2/V3…, T1/T2…, FX1…, FL1…, A1…).
  var lockedRows: Set<MacTrackRowID> = []
  var hiddenRows: Set<MacTrackRowID> = []

  /// Live hover pointer position (in timeline viewport X points and timeline seconds) for Blade & Skim.
  var hoverX: CGFloat?
  var hoverTime: Double?

  /// Inline project title rename in the desktop header bar.
  var renamingTitle = false
  var draftTitle = ""

  init() {
    let bw = UserDefaults.standard.double(forKey: "macEditor.browserWidth")
    let iw = UserDefaults.standard.double(forKey: "macEditor.inspectorWidth")
    let th = UserDefaults.standard.double(forKey: "macEditor.timelineHeight")
    browserWidth = bw >= 200 ? CGFloat(bw) : Self.defaultBrowserWidth
    inspectorWidth = iw >= 220 ? CGFloat(iw) : Self.defaultInspectorWidth
    timelineHeight = th >= 180 ? CGFloat(th) : Self.defaultTimelineHeight
  }

  /// Clamps left browser width to keep at least 320pt for the center preview.
  static func clampBrowser(_ proposed: CGFloat, totalWidth: CGFloat, inspectorWidth: CGFloat) -> CGFloat {
    let minW: CGFloat = totalWidth < 960 ? 200 : 220
    let hi = max(minW, min(480, totalWidth - inspectorWidth - 320))
    return min(hi, max(minW, proposed))
  }

  /// Clamps right inspector width to keep at least 320pt for the center preview.
  static func clampInspector(_ proposed: CGFloat, totalWidth: CGFloat, browserWidth: CGFloat) -> CGFloat {
    let minW: CGFloat = totalWidth < 960 ? 210 : 264
    let hi = max(minW, min(480, totalWidth - browserWidth - 320))
    return min(hi, max(minW, proposed))
  }

  /// Jointly resolves effective browser & inspector widths so the center preview always keeps >= 320pt
  /// in a small window. Uses MacTheme.gutter for the dividers between the panes.
  static func resolveWidths(totalWidth: CGFloat, browser: CGFloat, inspector: CGFloat,
                            browserCollapsed: Bool, inspectorCollapsed: Bool,
                            gutter: CGFloat = MacTheme.gutter) -> (browser: CGFloat, inspector: CGFloat) {
    let dividers: CGFloat = (browserCollapsed ? 0 : gutter) + (inspectorCollapsed ? 0 : gutter)
    let minPreview: CGFloat = 320
    let budget = max(0, totalWidth - dividers - minPreview)
    let minB: CGFloat = totalWidth < 960 ? 200 : 220
    let minI: CGFloat = totalWidth < 960 ? 210 : 264
    if browserCollapsed && inspectorCollapsed { return (0, 0) }
    if browserCollapsed {
      return (0, min(max(minI, inspector), max(minI, min(480, budget))))
    }
    if inspectorCollapsed {
      return (min(max(minB, browser), max(minB, min(480, budget))), 0)
    }
    var b = min(480, max(minB, browser))
    var i = min(480, max(minI, inspector))
    if b + i > budget {
      let scale = budget / max(1, b + i)
      b = max(minB, floor(b * scale))
      i = max(minI, floor(budget - b))
      if b + i > budget { b = max(180, budget - i) }
    }
    return (b, i)
  }

  /// Clamps timeline height to keep at least 220pt for the top preview row.
  static func clampTimeline(_ proposed: CGFloat, totalHeight: CGFloat) -> CGFloat {
    let hi = max(180, min(540, totalHeight - 240))
    return min(hi, max(180, proposed))
  }

  func toggleLock(_ lane: MacLaneKind) {
    if lockedLanes.contains(lane) { lockedLanes.remove(lane) } else { lockedLanes.insert(lane) }
  }

  func toggleHide(_ lane: MacLaneKind) {
    if hiddenLanes.contains(lane) { hiddenLanes.remove(lane) } else { hiddenLanes.insert(lane) }
  }

  func toggleLockRow(_ kind: MacTrackRowKind, row: Int) {
    let id = MacTrackRowID(kind: kind, row: row)
    if lockedRows.contains(id) { lockedRows.remove(id) } else { lockedRows.insert(id) }
  }

  func toggleHideRow(_ kind: MacTrackRowKind, row: Int) {
    let id = MacTrackRowID(kind: kind, row: row)
    if hiddenRows.contains(id) { hiddenRows.remove(id) } else { hiddenRows.insert(id) }
  }

  /// Adds a timeline marker at `t`, or removes an existing marker within 0.15s. Returns true if added.
  @discardableResult
  func toggleMarker(at t: Double) -> Bool {
    let clamped = max(0, t)
    if let idx = markers.firstIndex(where: { abs($0.time - clamped) <= 0.15 }) {
      markers.remove(at: idx)
      return false
    }
    markers.append(MacTimelineMarker(time: clamped, label: "M\(markers.count + 1)"))
    markers.sort { $0.time < $1.time }
    return true
  }

  /// Removes a specific marker by id.
  func removeMarker(_ id: UUID) {
    markers.removeAll { $0.id == id }
    if editingMarkerID == id { editingMarkerID = nil }
  }

  /// Updates a marker's custom label and color swatch.
  func updateMarker(_ id: UUID, label: String, colorHex: String) {
    guard let idx = markers.firstIndex(where: { $0.id == id }) else { return }
    markers[idx].label = label.trimmingCharacters(in: .whitespacesAndNewlines)
    markers[idx].colorHex = colorHex
  }

  /// Returns the previous or next marker timestamp relative to `t`, or nil if none exists.
  func adjacentMarkerTime(from t: Double, forward: Bool) -> Double? {
    let sorted = markers.map(\.time).sorted()
    let eps = 0.04
    return forward ? sorted.first(where: { $0 > t + eps }) : sorted.last(where: { $0 < t - eps })
  }

  // MARK: - Three-Point / In–Out Range Marks

  var hasInOut: Bool { inPoint != nil || outPoint != nil }

  func markIn(at t: Double, maxDuration: Double) {
    let clamped = max(0, min(maxDuration, t))
    inPoint = clamped
    if let o = outPoint, o <= clamped + 0.01 {
      outPoint = nil
    }
  }

  func markOut(at t: Double, maxDuration: Double) {
    let clamped = max(0, min(maxDuration, t))
    outPoint = clamped
    if let i = inPoint, clamped <= i + 0.01 {
      inPoint = nil
    }
  }

  func clearInOut() {
    inPoint = nil
    outPoint = nil
  }

  /// Resolves the active `[lo, hi]` range across `duration` (treating an unset In as `0` and an unset Out as `duration`).
  func effectiveRange(duration: Double) -> (lo: Double, hi: Double)? {
    guard hasInOut, duration > 0.02 else { return nil }
    let lo = max(0, min(duration, inPoint ?? 0))
    let hi = max(0, min(duration, outPoint ?? duration))
    return hi - lo >= 0.02 ? (lo, hi) : nil
  }
}

struct MacEditorTopBar: View {
  let model: TimelineEditorModel
  @Bindable var desktop: MacEditorState
  @Binding var exportOpen: Bool
  let saving: Bool
  let estimating: Bool
  let onClose: () -> Void
  let onSave: () -> Void
  /// Quick Finder (⌘K).
  var onQuickFinder: (() -> Void)? = nil
  /// Save as template (TemplatesPage.swift), and Templates: one put at the start of the video (TemplateMainBar.swift).
  var onSaveTemplate: (() -> Void)? = nil
  var onTemplates: (() -> Void)? = nil
  var onExportArchive: (() -> Void)? = nil
  @FocusState private var titleFocused: Bool

  var body: some View {
    HStack(spacing: 8) {
      // Left: Back to Projects + subtle auto-saved status
      HStack(spacing: 8) {
        Button(action: onClose) {
          HStack(spacing: 4) {
            Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
            Text("Projects").font(.system(size: 11.5, weight: .medium))
          }
          .foregroundStyle(MacTheme.textSecondary)
          .padding(.horizontal, 8).padding(.vertical, 4)
          .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
        .accessibilityIdentifier("timeline.close")

        HStack(spacing: 4) {
          Image(systemName: saving ? "arrow.triangle.2.circlepath" : "checkmark.circle.fill")
            .font(.system(size: 10.5))
            .foregroundStyle(saving ? MacTheme.textSecondary : MacTheme.accentText)
          Text(saving ? "Saving…" : "Saved \(Self.autoSaveTimeString(desktop.lastAutoSavedAt))")
            .font(.system(size: 10.5).monospacedDigit())
            .foregroundStyle(MacTheme.textSecondary)
            .lineLimit(1)
        }
      }

      Spacer(minLength: 8)

      // Center: Clean project title (a click renames it; the ✎ pencil beside it says so)
      Group {
        if desktop.renamingTitle {
          TextField("Project name", text: $desktop.draftTitle)
            .textFieldStyle(.plain)
            .multilineTextAlignment(.center)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
            .tint(MacTheme.accent)
            .focused($titleFocused)
            .frame(maxWidth: 240)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(MacTheme.accent.opacity(0.85), lineWidth: 1))
            .onSubmit {
              _ = model.store.rename(desktop.draftTitle)
              desktop.renamingTitle = false
            }
            .onChange(of: titleFocused) { _, focused in
              if !focused && desktop.renamingTitle {
                _ = model.store.rename(desktop.draftTitle)
                desktop.renamingTitle = false
              }
            }
            .onKeyPress(.escape) { desktop.renamingTitle = false; return .handled }
        } else {
          HStack(spacing: 4) {
            Text(model.store.title)
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(MacTheme.textPrimary)
              .lineLimit(1)
            Image(systemName: "pencil")
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(MacTheme.textMuted)
          }
          .padding(.horizontal, 10).padding(.vertical, 4)
          .contentShape(Rectangle())
          .onTapGesture(count: 1) {
            desktop.draftTitle = model.store.title == "Untitled video" ? "" : model.store.title
            desktop.renamingTitle = true
            DispatchQueue.main.async { titleFocused = true }
          }
          .accessibilityLabel("Rename project \(model.store.title)")
          .accessibilityIdentifier("timeline.renameTitle")
          .help("Click to rename project")
        }
      }
      .layoutPriority(1)

      Spacer(minLength: 8)

      // Right: Unified 6-group top bar (⌘K Quick Finder, AI / Edit Pilot, Layout ▾, ⋯ More, Quality, Gold Export) — never crushes title at 960pt!
      HStack(spacing: 6) {
        if let onQuickFinder {
          Button(action: onQuickFinder) {
            HStack(spacing: 4) {
              Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .semibold))
              Text("⌘K")
                .font(.system(size: 10.5, weight: .semibold).monospaced())
                .foregroundStyle(MacTheme.textMuted)
            }
            .foregroundStyle(MacTheme.textSecondary)
            .padding(.horizontal, 8)
            .frame(minWidth: 46, minHeight: 28)
            .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Quick Finder")
          .accessibilityIdentifier("timeline.quickFinder")
          .help("Quick Finder (⌘K)")
        }

        let active = desktop.showAIChat || desktop.aiChatPoppedOut
        Button {
          if desktop.aiChatPoppedOut {
            if !MacAIEditWindow.focusExistingIfOpen() {
              desktop.aiChatPoppedOut = false
              withAnimation(.easeInOut(duration: 0.18)) { desktop.showAIChat = true }
            }
          } else {
            withAnimation(.easeInOut(duration: 0.18)) { desktop.showAIChat.toggle() }
          }
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "sparkles").font(.system(size: 11, weight: .semibold))
            Text("AI Edit").font(.system(size: 11.5, weight: .bold))
          }
          .foregroundStyle(active ? MacTheme.accentForeground : MacTheme.accentText)
          .padding(.horizontal, 10).frame(height: 28)
          .background(active ? MacTheme.accent : MacTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 7))
          .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(MacTheme.accent.opacity(active ? 0 : 0.42), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(desktop.aiChatPoppedOut ? "Focus popped-out AI Edit window (⌘I)" : "Toggle AI Edit (⌘I)")
        .accessibilityLabel("AI Edit")
        .accessibilityIdentifier("mac.aiAgentToggle")

        // Unified Layout & Workspace switcher (Desktop 4-Pane | Vertical 50/50 | Presets | Pane toggles)
        Menu {
          Button {
            withAnimation(.easeInOut(duration: 0.18)) { desktop.verticalSplitMode = false }
          } label: {
            if !desktop.verticalSplitMode { Label("Desktop 4-Pane", systemImage: "checkmark") } else { Text("Desktop 4-Pane") }
          }
          Button {
            withAnimation(.easeInOut(duration: 0.18)) { desktop.verticalSplitMode = true }
          } label: {
            if desktop.verticalSplitMode { Label("Vertical 50/50 Split", systemImage: "checkmark") } else { Text("Vertical 50/50 Split") }
          }
          Divider()
          ForEach(MacLayoutPreset.allCases) { preset in
            Button {
              withAnimation(.easeInOut(duration: 0.18)) { desktop.applyLayoutPreset(preset) }
            } label: {
              if !desktop.verticalSplitMode && desktop.activeLayoutPreset == preset {
                Label(preset.rawValue, systemImage: "checkmark")
              } else {
                Text(preset.rawValue)
              }
            }
          }
          Divider()
          Button(desktop.browserCollapsed ? "Show Media Browser" : "Hide Media Browser") {
            withAnimation(.easeInOut(duration: 0.16)) { desktop.browserCollapsed.toggle() }
          }
          Button(desktop.inspectorCollapsed ? "Show Inspector" : "Hide Inspector") {
            withAnimation(.easeInOut(duration: 0.16)) {
              desktop.inspectorCollapsed.toggle()
            }
          }
        } label: {
          HStack(spacing: 4) {
            Image(systemName: desktop.verticalSplitMode ? "rectangle.split.2x1" : "rectangle.3.group")
              .font(.system(size: 11.5, weight: .semibold))
            Text(desktop.verticalSplitMode ? "50/50" : "Desktop")
              .font(.system(size: 11.5, weight: .semibold))
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
          }
          .foregroundStyle(desktop.verticalSplitMode ? MacTheme.accentText : MacTheme.textSecondary)
          .padding(.horizontal, 9).frame(height: 28)
          .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 7))
          .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .help("Workspace Layout & 50/50 Split (⌥⌘2)")
        .accessibilityLabel("Workspace layout")
        .accessibilityIdentifier("timeline.layout.menu")

        // Secondary tools tucked cleanly in ⋯ menu (Templates, Save as Template, Keyboard Shortcuts)
        Menu {
          if let onTemplates {
            Button(action: onTemplates) { Label("Templates", systemImage: "rectangle.stack") }
          }
          if let onSaveTemplate {
            Button(action: onSaveTemplate) { Label("Save as template", systemImage: "rectangle.stack.badge.plus") }
          }
          if let onExportArchive {
            Button(action: onExportArchive) { Label("Export Archive (.vaproj)…", systemImage: "archivebox") }
          }
          Divider()
          Button { desktop.showShortcuts = true } label: { Label("Keyboard Shortcuts (⌘/)", systemImage: "keyboard") }
        } label: {
          Image(systemName: "ellipsis.circle")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 28, height: 28)
            .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("More project tools")
        .accessibilityIdentifier("timeline.desktopMore")

        let proxyOn = PreviewProxyMonitor.shared.preferProxies
        Button {
          model.setPlaybackProxyMode(!proxyOn)
        } label: {
          HStack(spacing: 4) {
            Image(systemName: proxyOn ? "bolt.horizontal.circle.fill" : "film")
              .font(.system(size: 11, weight: .semibold))
            Text(proxyOn ? "Proxy" : "Original")
              .font(.system(size: 10.5, weight: .semibold))
          }
          .foregroundStyle(proxyOn ? MacTheme.accentText : MacTheme.textSecondary)
          .padding(.horizontal, 8)
          .frame(height: 28)
          .background(proxyOn ? MacTheme.accent.opacity(0.14) : MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 7))
          .overlay(
            RoundedRectangle(cornerRadius: 7)
              .strokeBorder(proxyOn ? MacTheme.accent.opacity(0.45) : MacTheme.subtleLine, lineWidth: 1)
          )
        }
        .buttonStyle(.plain)
        .help(proxyOn ? "Playing local proxies for smooth 4K scrubbing (exports always use original files). Click for Original." : "Playing original source files. Click to enable Proxy playback.")
        .accessibilityLabel(proxyOn ? "Playback mode: Proxy" : "Playback mode: Original")
        .accessibilityIdentifier("timeline.proxyMode")

        MacActivityPill(model: model, saving: saving, estimating: estimating)

        if let accessory = EditorHostRuntime.shared.workspaceTopBarAccessory(model: model, desktop: desktop) {
          accessory
        }

        ExportSettingsButton(store: model.store, open: $exportOpen)

        Button { desktop.showExportDialog = true } label: {
          HStack(spacing: 5) {
            Image(systemName: "square.and.arrow.up").font(.system(size: 11, weight: .bold))
            Text(saving ? "Saving…" : "Export")
              .font(.system(size: 11.5, weight: .bold))
          }
          .foregroundStyle(MacTheme.accentForeground)
          .padding(.horizontal, 12).frame(height: 28)
          .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .disabled(saving || estimating || model.nothingToSave)
        .opacity(saving || estimating || model.nothingToSave ? 0.5 : 1)
        .accessibilityIdentifier("timeline.save")
      }
    }
    .padding(.horizontal, 10)
    .frame(height: MacTheme.topBarHeight)
    .background(MacTheme.windowBg)
  }

  private static let autoSaveFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    return f
  }()

  private static func autoSaveTimeString(_ date: Date) -> String {
    autoSaveFormatter.string(from: date)
  }
}

/// Draggable 7pt dark gutter splitter between floating cards — invisible at rest, glows #56BECA on hover/drag.
struct MacSplitDivider: View {
  enum Axis { case vertical, horizontal }
  let axis: Axis
  let onDragStart: () -> Void
  let onDragChanged: (CGFloat) -> Void
  let onDragEnd: () -> Void
  let onReset: () -> Void

  @State private var hovering = false
  @State private var dragging = false
  @GestureState private var gestureActive = false

  private func finishDrag() {
    guard dragging else { return }
    dragging = false
    MacLiveResize.shared.endPaneDrag()
    onDragEnd()
  }

  var body: some View {
    ZStack {
      MacTheme.windowBg
      if dragging || hovering {
        Capsule()
          .fill(MacTheme.accent.opacity(dragging ? 0.95 : 0.6))
          .frame(width: axis == .vertical ? 2 : 44,
                 height: axis == .horizontal ? 2 : 44)
      }
    }
    .frame(width: axis == .vertical ? MacTheme.gutter : nil,
           height: axis == .horizontal ? MacTheme.gutter : nil)
    .contentShape(Rectangle())
    .onHover { hovering = $0 }
    .macCursor(axis == .vertical ? .resizeLeftRight : .resizeUpDown)
    .onTapGesture(count: 2, perform: onReset)
    .gesture(
      DragGesture(minimumDistance: 1, coordinateSpace: .global)
        .updating($gestureActive) { _, s, _ in s = true }
        .onChanged { v in
          if !dragging {
            dragging = true
            MacLiveResize.shared.beginPaneDrag()
            onDragStart()
          }
          onDragChanged(axis == .vertical ? v.translation.width : v.translation.height)
        }
        .onEnded { _ in finishDrag() }
    )
    .onChange(of: gestureActive) { _, active in
      if !active { finishDrag() }
    }
    .onDisappear { finishDrag() }
  }
}

/// A thin, invisible strip on a floating panel's edge that drags its width (double-click resets), with the resize cursor.
struct MacEdgeResizeHandle: View {
  let onDragStart: () -> Void
  let onDragChanged: (CGFloat) -> Void
  let onDragEnd: () -> Void
  let onReset: () -> Void

  @State private var hovering = false
  @State private var dragging = false
  @GestureState private var gestureActive = false

  private func finishDrag() {
    guard dragging else { return }
    dragging = false
    MacLiveResize.shared.endPaneDrag()
    onDragEnd()
  }

  var body: some View {
    ZStack {
      Color.clear
      if dragging || hovering {
        Capsule()
          .fill(MacTheme.accent.opacity(dragging ? 0.95 : 0.6))
          .frame(width: 2, height: 44)
      }
    }
    .frame(width: 8)
    .frame(maxHeight: .infinity)
    .contentShape(Rectangle())
    .onHover { hovering = $0 }
    .macCursor(.resizeLeftRight)
    .onTapGesture(count: 2, perform: onReset)
    .gesture(
      DragGesture(minimumDistance: 1, coordinateSpace: .global)
        .updating($gestureActive) { _, s, _ in s = true }
        .onChanged { v in
          if !dragging {
            dragging = true
            MacLiveResize.shared.beginPaneDrag()
            onDragStart()
          }
          onDragChanged(v.translation.width)
        }
        .onEnded { _ in finishDrag() }
    )
    .onChange(of: gestureActive) { _, active in
      if !active { finishDrag() }
    }
    .onDisappear { finishDrag() }
    .accessibilityLabel("Resize AI Edit")
  }
}

/// Main 4-pane desktop workspace container. A pane worked out in a view of its own: what its content reads (the edit,
/// for the preview and the inspector) is this view's to watch, not the workspace's, so a change to the edit, every step
/// of a drag, doesn't make every pane again: the media browser, the inspector and the timeline's frame. The timeline's
/// toolbar is one too.
struct DeferredPane<Content: View>: View {
  let content: () -> Content
  var body: some View { content() }
}

struct MacDesktopWorkspace<Browser: View, Preview: View, Inspector: View, Timeline: View, AIDrawer: View>: View {
  let model: TimelineEditorModel
  @Bindable var desktop: MacEditorState
  @Binding var exportOpen: Bool
  var aiActiveProvider: LocalAIProviderID = .claude
  var aiWorking: Bool = false
  let saving: Bool
  let estimating: Bool
  let onClose: () -> Void
  let onSave: () -> Void
  var onQuickFinder: (() -> Void)? = nil
  /// Save as template (TemplatesPage.swift), and Templates: one put at the start of the video (TemplateMainBar.swift).
  var onSaveTemplate: (() -> Void)? = nil
  var onTemplates: (() -> Void)? = nil
  var onExportArchive: (() -> Void)? = nil
  @ViewBuilder let browser: () -> Browser
  @ViewBuilder let preview: () -> Preview
  @ViewBuilder let inspector: () -> Inspector
  @ViewBuilder let timeline: () -> Timeline
  @ViewBuilder let aiDrawer: () -> AIDrawer

  @State private var dragBase: CGFloat = 0

  var body: some View {
    GeometryReader { geo in
      let pad = MacTheme.outerPad
      let isVerticalSplit = desktop.verticalSplitMode
      let showMacDockedAI = desktop.showAIChat && !desktop.aiChatPoppedOut && desktop.aiChatDocked && geo.size.width >= 1180
      let showDockedAI = showMacDockedAI
      let showFloatingAI = desktop.showAIChat && !desktop.aiChatPoppedOut && !showMacDockedAI
      let aiDrawerW: CGFloat = showDockedAI ? MacEditorState.clampAIChat(desktop.aiChatWidth, windowWidth: geo.size.width) : 0
      let mainW = max(320, geo.size.width - pad * 2 - (showDockedAI ? aiDrawerW + MacTheme.gutter : 0))
      let innerH = max(380, geo.size.height - MacTheme.topBarHeight - pad)
      let resolved = MacEditorState.resolveWidths(totalWidth: mainW, browser: desktop.browserWidth,
                                                  inspector: desktop.inspectorWidth,
                                                  browserCollapsed: desktop.browserCollapsed,
                                                  inspectorCollapsed: desktop.inspectorCollapsed)
      let effBrowserW = resolved.browser
      let effInspectorW = resolved.inspector
      let effTimelineH: CGFloat = MacEditorState.clampTimeline(desktop.timelineHeight, totalHeight: innerH)

      ZStack(alignment: .bottomTrailing) {
        VStack(spacing: 0) {
          MacEditorTopBar(model: model, desktop: desktop, exportOpen: $exportOpen,
                          saving: saving, estimating: estimating, onClose: onClose, onSave: onSave,
                          onQuickFinder: onQuickFinder,
                          onSaveTemplate: onSaveTemplate, onTemplates: onTemplates, onExportArchive: onExportArchive)

          HStack(spacing: 0) {
            if isVerticalSplit {
              // Vertical 50/50 Split: full-height 9:16 stage on left, Browser/Inspector + Timeline stacked on right
              let minLeft: CGFloat = 320
              let maxLeft: CGFloat = max(minLeft, mainW - 420 - MacTheme.gutter)
              let leftW = min(maxLeft, max(minLeft, desktop.verticalSplitPreviewWidth))
              HStack(spacing: 0) {
                DeferredPane(content: preview)
                  .frame(width: leftW)
                  .frame(maxHeight: .infinity)
                  .background(MacTheme.panelBg)
                  .clipShape(RoundedRectangle(cornerRadius: MacTheme.panelRadius))

                MacSplitDivider(axis: .vertical,
                                onDragStart: { dragBase = leftW },
                                onDragChanged: { dx in
                                  let next = min(maxLeft, max(minLeft, dragBase + dx))
                                  desktop.verticalSplitPreviewWidth = next
                                },
                                onDragEnd: {
                                  UserDefaults.standard.set(Double(desktop.verticalSplitPreviewWidth), forKey: "macEditor.verticalSplitPreviewWidth")
                                },
                                onReset: {
                                  desktop.verticalSplitPreviewWidth = 480
                                  UserDefaults.standard.set(480.0, forKey: "macEditor.verticalSplitPreviewWidth")
                                })

                VStack(spacing: 0) {
                  // Upper right panel: Browser / Inspector switcher (or AI Drawer when toggled on)
                  VStack(spacing: 0) {
                    HStack(spacing: 6) {
                      ForEach(MacEditorState.VerticalRightTab.allCases, id: \.self) { tab in
                        let on = desktop.verticalRightTab == tab
                        Button { desktop.verticalRightTab = tab } label: {
                          Text(tab.rawValue)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(on ? MacTheme.accentForeground : MacTheme.textSecondary)
                            .padding(.horizontal, 12).frame(height: 30)
                            .background(on ? MacTheme.accent : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                      }
                      Spacer()
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(MacTheme.headerBg)
                    Rectangle().fill(MacTheme.hairline).frame(height: 1)
                    if desktop.verticalRightTab == .browser {
                      DeferredPane(content: browser)
                    } else {
                      DeferredPane(content: inspector)
                    }
                  }
                  .frame(maxWidth: .infinity, maxHeight: .infinity)
                  .background(MacTheme.panelBg)
                  .clipShape(RoundedRectangle(cornerRadius: MacTheme.panelRadius))

                  MacSplitDivider(axis: .horizontal,
                                  onDragStart: { dragBase = effTimelineH },
                                  onDragChanged: { dy in desktop.timelineHeight = MacEditorState.clampTimeline(dragBase - dy, totalHeight: innerH) },
                                  onDragEnd: { desktop.persistPaneSizes() },
                                  onReset: { desktop.timelineHeight = MacEditorState.defaultTimelineHeight; desktop.persistPaneSizes() })

                  DeferredPane(content: timeline)
                    .frame(height: effTimelineH)
                    .frame(maxWidth: .infinity)
                    .background(MacTheme.panelBg)
                    .clipShape(RoundedRectangle(cornerRadius: MacTheme.panelRadius))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
              }
            } else {
            VStack(spacing: 0) {
              // Upper 3-card row: Browser | Player | Inspector
              HStack(spacing: 0) {
                if !desktop.browserCollapsed {
                  DeferredPane(content: browser)
                    .frame(width: effBrowserW)
                    .frame(maxHeight: .infinity)
                    .background(MacTheme.panelBg)
                    .clipShape(RoundedRectangle(cornerRadius: MacTheme.panelRadius))

                  MacSplitDivider(axis: .vertical,
                                  onDragStart: { dragBase = effBrowserW },
                                  onDragChanged: { dx in desktop.browserWidth = MacEditorState.clampBrowser(dragBase + dx, totalWidth: mainW, inspectorWidth: effInspectorW) },
                                  onDragEnd: { desktop.persistPaneSizes() },
                                  onReset: { desktop.browserWidth = MacEditorState.defaultBrowserWidth; desktop.persistPaneSizes() })
                }

                DeferredPane(content: preview)
                  .frame(maxWidth: .infinity, maxHeight: .infinity)
                  .background(MacTheme.panelBg)
                  .clipShape(RoundedRectangle(cornerRadius: MacTheme.panelRadius))

                if !desktop.inspectorCollapsed {
                  MacSplitDivider(axis: .vertical,
                                  onDragStart: { dragBase = effInspectorW },
                                  onDragChanged: { dx in desktop.inspectorWidth = MacEditorState.clampInspector(dragBase - dx, totalWidth: mainW, browserWidth: effBrowserW) },
                                  onDragEnd: { desktop.persistPaneSizes() },
                                  onReset: { desktop.inspectorWidth = MacEditorState.defaultInspectorWidth; desktop.persistPaneSizes() })

                  DeferredPane(content: inspector)
                    .frame(width: effInspectorW)
                    .frame(maxHeight: .infinity)
                    .background(MacTheme.panelBg)
                    .clipShape(RoundedRectangle(cornerRadius: MacTheme.panelRadius))
                }
              }
              .frame(maxHeight: .infinity)

              // Horizontal gutter splitter between top cards and bottom timeline card
              MacSplitDivider(axis: .horizontal,
                              onDragStart: { dragBase = effTimelineH },
                              onDragChanged: { dy in desktop.timelineHeight = MacEditorState.clampTimeline(dragBase - dy, totalHeight: innerH) },
                              onDragEnd: { desktop.persistPaneSizes() },
                              onReset: { desktop.timelineHeight = MacEditorState.defaultTimelineHeight; desktop.persistPaneSizes() })

              // Bottom full-width Timeline card
              DeferredPane(content: timeline)
                .frame(height: effTimelineH)
                .frame(maxWidth: .infinity)
                .background(MacTheme.panelBg)
                .clipShape(RoundedRectangle(cornerRadius: MacTheme.panelRadius))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Docked full-height AI Side-Drawer (Edit Pilot), width dragged on left
            if showDockedAI {
              MacSplitDivider(axis: .vertical,
                              onDragStart: { dragBase = aiDrawerW },
                              onDragChanged: { dx in
                                desktop.aiChatWidth = MacEditorState.clampAIChat(dragBase - dx, windowWidth: geo.size.width)
                              },
                              onDragEnd: { desktop.persistPaneSizes() },
                              onReset: { desktop.aiChatWidth = MacEditorState.defaultAIChatWidth; desktop.persistPaneSizes() })
              DeferredPane(content: aiDrawer)
                .frame(width: aiDrawerW)
                .frame(maxHeight: .infinity)
                .background(MacTheme.panelBg)
                .clipShape(RoundedRectangle(cornerRadius: MacTheme.panelRadius))
                .overlay(RoundedRectangle(cornerRadius: MacTheme.panelRadius).strokeBorder(MacTheme.accent.opacity(0.30), lineWidth: 1))
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
          }
          .padding(.horizontal, pad)
          .padding(.bottom, pad)
        }
        .frame(width: geo.size.width, height: geo.size.height)

        if showFloatingAI {
          let cardW = MacEditorState.clampAIFloat(desktop.aiFloatWidth, windowWidth: geo.size.width)
          let maxAvailH = max(220, geo.size.height - MacTheme.topBarHeight - 28)
          let cardH = min(590, maxAvailH)
          DeferredPane(content: aiDrawer)
            .frame(width: cardW, height: cardH)
            .background(MacTheme.panelBg)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(MacTheme.accent.opacity(0.38), lineWidth: 1))
            .shadow(color: .black.opacity(0.55), radius: 22, x: 0, y: 10)
            .overlay(alignment: .leading) {
              MacEdgeResizeHandle(
                onDragStart: { dragBase = cardW },
                onDragChanged: { dx in desktop.aiFloatWidth = MacEditorState.clampAIFloat(dragBase - dx, windowWidth: geo.size.width) },
                onDragEnd: { desktop.persistPaneSizes() },
                onReset: { desktop.aiFloatWidth = MacEditorState.defaultAIFloatWidth; desktop.persistPaneSizes() }
              )
              .offset(x: -3)
            }
            .padding(.trailing, 14)
            .padding(.bottom, 14)
            .transition(.move(edge: .trailing).combined(with: .opacity))
        }
      }
      .frame(width: geo.size.width, height: geo.size.height)
      .background(MacTheme.windowBg)
    }
    .onAppear {
      // Eagerly register AppKit NSWindow live-resize observers before the user's first window resize.
      _ = MacLiveResize.shared
    }
    .onGeometryChange(for: Bool.self) { $0.size.width >= 1180 } action: { wide in
      if desktop.wideEnoughForAIChat != wide { desktop.wideEnoughForAIChat = wide }
    }
    .onReceive(NotificationCenter.default.publisher(for: .mediaFoldersChanged)) { note in
      guard (note.object as? String) == nil || (note.object as? String) == model.store.name else { return }
      if let saved = MacDesktopSessionState.load(from: model.store.dir) {
        desktop.mediaFolders = saved.mediaFolders
        desktop.emptyMediaFolders = saved.emptyMediaFolders
      }
    }
    // (an element of its own that contains the rest: on a plain container the identifier went onto every control in
    // it, so no test could find Save, Undo or a clip by its own)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("mac.desktopWorkspace")
  }
}
