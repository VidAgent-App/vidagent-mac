// Center Player Card & Desktop Transport Bar for the Mac desktop editor:
// - 46pt #303030 Player header bar (flush with Browser & Inspector headers)
// - Clean #262626 video canvas with zoom presets & #56BECA hover-skim indicator
// - 40pt #262626 transport bar: #56BECA cyan current timecode / total + mini level meter on left,
//   crisp white Play/Pause center, bordered Ratio & Zoom pills + Fullscreen on right
import AVFoundation
import SwiftUI
import CoreGraphics
import VideoAgentCore

/// Pure adaptive layout policy for the Mac desktop Player transport bar so timecode and right controls never clip even at 320pt width.
struct MacDesktopPreviewTransportLayout: Equatable {
  let showFrameStep: Bool
  let showMeters: Bool
  let showCrop: Bool
  let showUtilityToggles: Bool
  let showKeyframes: Bool
  let showZoom: Bool
  let compactTimecode: Bool
  let compactRatio: Bool

  // Shared control sizing constants used by BOTH the rendered transport bar and `estimatedMaxContentWidth`.
  static let frameStepWidth: CGFloat = 24
  static let utilityButtonWidth: CGFloat = 21
  static let zoomMaxWidth: CGFloat = 37
  static let compactRatioMaxWidth: CGFloat = 46
  static let regularRatioMaxWidth: CGFloat = 59
  static let meterTargetWidth: CGFloat = 20
  static let playButtonWidth: CGFloat = 26
  static let keyframeButtonWidth: CGFloat = 26
  static let fullscreenButtonWidth: CGFloat = 22

  static func resolve(width: CGFloat) -> Self {
    // The thresholds strictly satisfy `estimatedMaxContentWidth <= width` for every width 320...1200
    // while showing all 5 tools + Keyframes by 550pt and full timecode by 588pt (default 1280pt launch Player = 590pt).
    return Self(
      showFrameStep: width >= 520,
      showMeters: width >= 415,
      showCrop: width >= 380,
      showUtilityToggles: width >= 465,
      showKeyframes: width >= 550,
      showZoom: width >= 320,
      compactTimecode: width < 588,
      compactRatio: width < 360
    )
  }

  /// Conservative upper-bound total width (in points) of all visible transport elements, worst-case labels, and every internal + outer gap.
  var estimatedMaxContentWidth: CGFloat {
    let hPad: CGFloat = compactTimecode ? 16 : 24
    let timecodeW: CGFloat = compactTimecode ? 124 : 152
    let outerGap: CGFloat = compactTimecode ? 4 : 6
    let metersW: CGFloat = showMeters ? (Self.meterTargetWidth + 4 + outerGap) : 0
    let playW = Self.playButtonWidth
    let centerW: CGFloat = showFrameStep ? (Self.frameStepWidth + 2 + playW + 2 + Self.frameStepWidth) : playW
    let kfW: CGFloat = showKeyframes ? (Self.keyframeButtonWidth * 2) : 0
    let cropW: CGFloat = showCrop ? Self.utilityButtonWidth : 0
    let utilW: CGFloat = showUtilityToggles ? (Self.utilityButtonWidth * 2) : 0
    let zoomW: CGFloat = showZoom ? Self.zoomMaxWidth : 0 // worst-case "200%" + horizontal padding
    let ratioW: CGFloat = compactRatio ? Self.compactRatioMaxWidth : Self.regularRatioMaxWidth // constrained pill width
    let fsW = Self.fullscreenButtonWidth
    let rightCount = (showKeyframes ? 2 : 0) + (showCrop ? 1 : 0) + (showUtilityToggles ? 2 : 0) + (showZoom ? 1 : 0) + 2
    let rightGaps = CGFloat(max(0, rightCount - 1)) * outerGap
    // Outer HStack holds timecode, [meters], Spacer(minLength:2), center, Spacer(minLength:2), rightGroup (4 gaps + 2*2pt spacers).
    let outerTotal = outerGap * 4 + 4
    return hPad + timecodeW + metersW + centerW + kfW + cropW + utilW + zoomW + ratioW + fsW + rightGaps + outerTotal
  }

  /// The player's two timecodes: a pinned source clip's own position and length while one is showing, else the
  /// timeline's playhead and length.
  @MainActor static func timecode(
    source: (time: Double, duration: Double)?, timeline: (time: Double, length: Double), fps: Int
  ) -> (current: String, total: String) {
    let rate = max(1, fps)
    if let source {
      let total = max(source.time, source.duration)
      return (TimelineEditor.frameClock(source.time, fps: rate), TimelineEditor.frameClock(total, fps: rate))
    }
    return (TimelineEditor.frameClock(timeline.time, fps: rate), TimelineEditor.frameClock(timeline.length, fps: rate))
  }

  /// The source time one frame before or after `time` (`frames` is -1 or 1). It aims at the middle of that frame: the
  /// source player seeks on a hundredth-of-a-second grid, which from a frame's edge lands on its neighbour.
  static func steppedSourceTime(from time: Double, frames: Int, fps: Int, duration: Double) -> Double {
    let rate = Double(max(1, fps))
    let frame = (max(0, time.isFinite ? time : 0) * rate).rounded(.down)
    let target = (max(0, frame + Double(frames)) + 0.5) / rate
    return duration > 0 ? min(duration, target) : target
  }
}

struct MacDesktopPreview<PreviewContent: View>: View {
  let model: TimelineEditorModel
  @Bindable var desktop: MacEditorState
  let keyframePanelAllows: Bool
  let fullScreenOpens: Bool
  let onPlayPause: () -> Void
  let onFullScreen: () -> Void
  let onOpenRatio: () -> Void
  var onOpenCrop: (() -> Void)? = nil
  let onAddSourceMain: (ImportedClip, ClosedRange<Double>?) -> Void
  let onAddSourceOverlay: (ImportedClip, ClosedRange<Double>?) -> Void
  @ViewBuilder let previewContent: () -> PreviewContent
  @State private var showRemoveBGJobs = false

  var body: some View {
    playerPane
      .background(LookTrialKeepZone())
  }

  private var playerPane: some View {
    VStack(spacing: 0) {
      playerHeader
      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      // Video canvas stage: keep Program Timeline mounted underneath Media Bin Source Preview so hover-scrub exit never tears down AVPlayerLayer to black
      GeometryReader { geo in
        let hovering = desktop.hoverPreviewClip != nil
        let activeSource = desktop.hoverPreviewClip ?? desktop.previewingSourceClip
        let timelineEmpty = model.cut.pieces.isEmpty && model.cut.clipOverlays.isEmpty && model.cut.texts.isEmpty && model.cut.overlays.isEmpty
        ZStack {
          if timelineEmpty {
            let emptyStage = model.ground
              .aspectRatio(max(0.2, model.aspect), contentMode: .fit)
              .overlay { Rectangle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1) }
              .animation(.easeInOut(duration: 0.22), value: model.aspect)
              .accessibilityElement(children: .ignore)
              .accessibilityLabel("Preview canvas")
              .accessibilityValue(model.desktopRatioReadout)
              .accessibilityIdentifier("mac.preview.emptyCanvas")
            Group {
              if let z = desktop.previewZoom.scale {
                ScrollView([.horizontal, .vertical], showsIndicators: true) {
                  emptyStage
                    .frame(width: geo.size.width * z, height: geo.size.height * z)
                }
                .onTapGesture(count: 2) { desktop.previewZoom = .fit }
              } else {
                emptyStage
                  .padding(18)
                  .frame(width: geo.size.width, height: geo.size.height)
              }
            }
            .overlay {
              if desktop.showSafeZones { MacSafeZoneOverlay() }
            }
            .overlay(alignment: .top) {
              if desktop.showVoiceoverHUD && desktop.showVoiceoverTeleprompter && activeSource == nil {
                MacDesktopVoiceoverPrompter(recording: model.recordingFrom != nil) {
                  desktop.showVoiceoverTeleprompter = false
                }
                .padding(.top, 10)
              }
            }
            .overlay(alignment: .bottom) {
              if desktop.showVoiceoverHUD && activeSource == nil {
                MacVoiceoverHUD(model: model, desktop: desktop)
                  .padding(.bottom, 10)
                  .transition(.move(edge: .bottom).combined(with: .opacity))
              }
            }
            .opacity(activeSource == nil ? 1 : 0)
            .allowsHitTesting(activeSource == nil)
          } else {
            let stage = previewContent()
            Group {
              if let z = desktop.previewZoom.scale {
                ScrollView([.horizontal, .vertical], showsIndicators: true) {
                  stage
                    .frame(width: geo.size.width * z, height: geo.size.height * z)
                }
                .onTapGesture(count: 2) { desktop.previewZoom = .fit }
              } else {
                stage
                  .padding(18)
                  .frame(width: geo.size.width, height: geo.size.height)
              }
            }
            .overlay {
              if desktop.showSafeZones {
                MacSafeZoneOverlay()
              }
            }
            .overlay {
              // (the box is the selected sticker's own: Motion track chosen for it, or tracked this session)
              if desktop.stickerSubTab == .tracking, let j = model.selectedOverlay, model.cut.overlays.indices.contains(j),
                 desktop.motionTrack.isOn(for: model.cut.overlays[j].token.id, hasKeyframes: !model.cut.overlays[j].keyframes.isEmpty) {
                MacMotionTrackBoxOverlay(box: $desktop.motionTrack.box, aspect: max(0.2, model.aspect))
                  .padding(desktop.previewZoom == .fit ? 18 : 0)
              }
            }
            .overlay(alignment: .topLeading) {
              VStack(alignment: .leading, spacing: 6) {
                if desktop.shuttleRate != 0 && desktop.shuttleRate != 1 {
                  let label = desktop.shuttleRate > 0 ? "\(Int(desktop.shuttleRate))× ▸▸" : "◂◂ \(Int(abs(desktop.shuttleRate)))×"
                  Text(label)
                    .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(MacTheme.accentForeground)
                    .padding(.horizontal, 8).padding(.vertical, 3.5)
                    .background(MacTheme.accent, in: Capsule())
                    .allowsHitTesting(false)
                }
                if desktop.showScopes && activeSource == nil {
                  MacVideoScopesOverlay(model: model, desktop: desktop, stageSize: geo.size)
                }
              }
              .padding(10)
            }
            .overlay(alignment: .top) {
              if desktop.showVoiceoverHUD && desktop.showVoiceoverTeleprompter && activeSource == nil {
                MacDesktopVoiceoverPrompter(recording: model.recordingFrom != nil) {
                  desktop.showVoiceoverTeleprompter = false
                }
                .padding(.top, 10)
              }
            }
            .overlay(alignment: .bottom) {
              if desktop.showVoiceoverHUD && activeSource == nil {
                MacVoiceoverHUD(model: model, desktop: desktop)
                  .padding(.bottom, 10)
                  .transition(.move(edge: .bottom).combined(with: .opacity))
              }
            }
            .opacity(activeSource == nil ? 1 : 0)
            .allowsHitTesting(activeSource == nil)
            .accessibilityHidden(activeSource != nil)
          }

          if let sourceClip = activeSource {
            let isPinnedSource = desktop.previewingSourceClip?.id == sourceClip.id && !hovering
            MacBrowserSourcePreviewView(
              clip: sourceClip,
              pool: desktop.sourcePreviewPool,
              fps: max(1, model.cut.fps),
              isHoverPreview: !isPinnedSource,
              externalSeekTime: hovering ? desktop.hoverPreviewSeekTime : desktop.sourcePreviewSeekTime,
              selectedRange: Binding(
                get: { isPinnedSource ? desktop.sourcePreviewRange : nil },
                set: { next in
                  guard isPinnedSource else { return }
                  desktop.sourcePreviewRange = next
                  desktop.pickedMediaTrims[sourceClip.id] = next
                }
              ),
              onAddToMain: { range in
                desktop.hoverPreviewClip = nil
                desktop.hoverPreviewSeekTime = nil
                desktop.previewingSourceClip = nil
                desktop.sourcePreviewRange = nil
                desktop.sourcePreviewSeekTime = nil
                onAddSourceMain(sourceClip, range)
              },
              onAddAsOverlay: { range in
                desktop.hoverPreviewClip = nil
                desktop.hoverPreviewSeekTime = nil
                desktop.previewingSourceClip = nil
                desktop.sourcePreviewRange = nil
                desktop.sourcePreviewSeekTime = nil
                onAddSourceOverlay(sourceClip, range)
              },
              onDismiss: {
                desktop.hoverPreviewClip = nil
                desktop.hoverPreviewSeekTime = nil
                desktop.previewingSourceClip = nil
                desktop.sourcePreviewRange = nil
                desktop.sourcePreviewSeekTime = nil
              }
            )
            .id("mac-source-preview")
            .frame(width: geo.size.width, height: geo.size.height)
          }
        }
      }
      .background(MacTheme.stageBg)
      .clipped()

      // Single unified transport bar: hidden when pinned video/audio Source Preview provides its own interactive transport & I/O bar.
      let sourceOwnsTransport = desktop.hoverPreviewClip == nil && desktop.previewingSourceClip != nil && desktop.previewingSourceClip?.kind != .photo
      if !sourceOwnsTransport {
        GeometryReader { barGeo in
          transportBar(width: barGeo.size.width)
        }
        .frame(height: 40)
      }
    }
    .background(MacTheme.panelBg)
    .overlay {
      if showRemoveBGJobs && desktop.hoverPreviewClip == nil && desktop.previewingSourceClip == nil {
        MacPlayerRemoveBGJobsOverlay(
          store: model.store,
          showJobs: $showRemoveBGJobs,
          onCancelled: { model.show("Background removal cancelled", for: 1.4) }
        )
      }
    }
    .onChange(of: model.playing) { _, playing in
      if playing {
        desktop.hoverPreviewClip = nil
        desktop.hoverPreviewSeekTime = nil
        desktop.previewingSourceClip = nil
        desktop.sourcePreviewSeekTime = nil
      }
    }
    .onChange(of: desktop.previewingSourceClip?.id) { _, id in
      if id != nil {
        model.pause()
        showRemoveBGJobs = false
      } else if desktop.hoverPreviewClip == nil && !model.playing {
        model.syncClipOverlayPlayers()
      }
      // A clip no longer pinned must not start playing later, when the pointer merely passes over its card.
      if id == nil { desktop.sourcePreviewPool.cancelAutoplay() }
    }
    .onChange(of: desktop.hoverPreviewClip?.id) { _, id in
      if id != nil {
        if model.playing { model.pause() }
      } else if desktop.previewingSourceClip == nil && !model.playing {
        model.syncClipOverlayPlayers()
      }
    }
  }

  private var playerHeaderTitle: String {
    if let src = desktop.hoverPreviewClip ?? desktop.previewingSourceClip {
      switch src.kind {
      case .video: return "Previewing — video"
      case .audio: return "Previewing — audio"
      case .photo: return "Previewing — photo"
      }
    }
    if let t = model.lookTrial { return "Previewing — \(t.tab)" }
    if desktop.shuttleRate != 0 {
      let r = Int(abs(desktop.shuttleRate))
      return desktop.shuttleRate > 0 ? "Player  x\(r)" : "Player  -x\(r)"
    }
    return "Player"
  }

  private var playerHeader: some View {
    let previewingSource = desktop.hoverPreviewClip != nil || desktop.previewingSourceClip != nil
    let tryingLook = model.lookTrial != nil && !previewingSource
    return HStack(spacing: 8) {
      MacPlayerHeaderRemoveBGButton(
        store: model.store,
        previewingSource: previewingSource || tryingLook,
        fallbackTitle: playerHeaderTitle,
        showJobs: $showRemoveBGJobs
      )
      if tryingLook {
        // (the look being tried taken off, the edit back in the player: the tile tapped again does the same)
        Button { model.endLookTrial() } label: {
          Image(systemName: "xmark.circle.fill")
            .font(.system(size: 14))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("mac.player.endPreview")
        .accessibilityLabel("Stop previewing")
        .help("Stop previewing")
      }
      Spacer(minLength: 4)
      if desktop.previewZoom != .fit {
        Button { desktop.previewZoom = .fit } label: {
          Text("Reset Fit")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(MacTheme.accentText)
            .padding(.horizontal, 7).frame(height: 20)
            .background(MacTheme.toggleWell, in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .help("Reset preview zoom to Fit")
      }
      Menu {
        ForEach(MacPreviewZoom.allCases, id: \.self) { z in
          Button { desktop.previewZoom = z } label: {
            HStack {
              Text("Zoom: \(z.title)")
              if desktop.previewZoom == z { Image(systemName: "checkmark") }
            }
          }
        }
        Divider()
        Button(desktop.showMeters ? "Hide Audio Meters" : "Show Audio Meters") {
          desktop.showMeters.toggle()
        }
        Button(desktop.showSafeZones ? "Hide 9:16 Safe-Zone Guides" : "Show 9:16 Safe-Zone Guides") {
          desktop.showSafeZones.toggle()
        }
        Button(desktop.showScopes ? "Turn off Color Oscilloscope (⌥W)" : "Turn on Color Oscilloscope (⌥W)") {
          desktop.showScopes.toggle()
        }
        if desktop.showScopes {
          ForEach(MacScopeMode.allCases) { mode in
            Button { desktop.scopeMode = mode } label: {
              HStack {
                Text("Scope: \(mode.title)")
                if desktop.scopeMode == mode { Image(systemName: "checkmark") }
              }
            }
          }
        }
        Divider()
        Menu("Preview Quality") {
          ForEach(MacPreviewQuality.allCases) { q in
            Button {
              desktop.previewQuality = q
              model.setPreviewQuality(q)
              let sz = TimelineEditorModel.previewRenderSize(for: model.format, quality: q)
              let resLabel = sz.map { " (\(Int($0.width))×\(Int($0.height)))" } ?? ""
              model.show("Preview: \(q.rawValue)\(resLabel)", for: 1.4)
            } label: {
              HStack {
                Text(q.rawValue)
                if desktop.previewQuality == q { Image(systemName: "checkmark") }
              }
            }
          }
        }
      } label: {
        Image(systemName: "line.3.horizontal")
          .font(.system(size: 12.5, weight: .regular))
          .foregroundStyle(MacTheme.textMuted)
          .frame(width: 24, height: 24)
          .contentShape(Rectangle())
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .help("Player Options")
    }
    .padding(.horizontal, 12)
    .frame(height: MacTheme.headerHeight)
    .background(MacTheme.headerBg)
  }

  private func transportBar(width: CGFloat) -> some View {
    let layout = MacDesktopPreviewTransportLayout.resolve(width: width)
    let tcFontSize: CGFloat = layout.compactTimecode ? 10 : 11.5
    let tcSpacing: CGFloat = layout.compactTimecode ? 2 : 4
    let rawRatio = model.desktopRatioReadout
    let ratioLabel = (layout.compactRatio && rawRatio == "Original") ? "Orig" : rawRatio
    return HStack(spacing: layout.compactTimecode ? 4 : 6) {
      // Left: Frame-accurate HH:MM:SS:FF cyan current timecode / white total (never clips down to 320pt)
      if let hoverClip = desktop.hoverPreviewClip, hoverClip.kind != .photo {
        let hoverT = desktop.hoverPreviewSeekTime ?? 0
        let hoverDur = max(hoverT, desktop.sourcePreviewPool.activeDuration > 0
          ? desktop.sourcePreviewPool.activeDuration
          : (model.cut.sourceLength[hoverClip.id] ?? 0))
        let fps = max(1, model.cut.fps)
        let hoverText = TimelineEditor.frameClock(hoverT, fps: fps)
        let hoverDurText = TimelineEditor.frameClock(hoverDur, fps: fps)
        HStack(spacing: tcSpacing) {
          Text(hoverText)
            .foregroundStyle(MacTheme.accentText)
          Text("/")
            .foregroundStyle(MacTheme.textMuted)
          Text(hoverDurText)
            .foregroundStyle(MacTheme.textPrimary)
        }
        .font(.system(size: tcFontSize, weight: .medium).monospacedDigit())
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(TimelineEditor.centisecondClock(hoverT)) / \(TimelineEditor.centisecondClock(hoverDur))")
        .accessibilityValue(String(format: "%.3f", hoverDur))
        .accessibilityIdentifier("timeline.time")
      } else if let pinned = desktop.previewingSourceClip, pinned.kind != .photo {
        // A pinned source clip shows its own position and length here too (its length is read from this readout).
        let pool = desktop.sourcePreviewPool
        let _ = pool.seekRevision
        let liveTick = pool.isPlaying && pool.activeClipID == pinned.id
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !liveTick)) { _ in
          let srcT: Double = pool.displayTime(for: pinned.id, fallback: desktop.sourcePreviewSeekTime ?? 0)
          let knownDur: Double = model.cut.sourceLength[pinned.id] ?? 0
          let liveDur: Bool = pool.activeClipID == pinned.id && pool.activeDuration > 0
          let srcDur: Double = max(srcT, liveDur ? pool.activeDuration : knownDur)
          let tc = MacDesktopPreviewTransportLayout.timecode(
            source: (time: srcT, duration: srcDur), timeline: (time: 0, length: model.cut.videoLength), fps: model.cut.fps)
          HStack(spacing: tcSpacing) {
            Text(tc.current)
              .foregroundStyle(MacTheme.accentText)
            Text("/")
              .foregroundStyle(MacTheme.textMuted)
            Text(tc.total)
              .foregroundStyle(MacTheme.textPrimary)
          }
          .font(.system(size: tcFontSize, weight: .medium).monospacedDigit())
          .lineLimit(1)
          .fixedSize()
          .accessibilityElement(children: .ignore)
          .accessibilityLabel("\(TimelineEditor.centisecondClock(srcT)) / \(TimelineEditor.centisecondClock(srcDur))")
          .accessibilityValue(String(format: "%.3f", srcDur))
          .accessibilityIdentifier("timeline.time")
        }
      } else {
        let timelineEmpty = model.cut.pieces.isEmpty && model.cut.videoLength <= 0
        PlayheadReader(model: model) { liveTime in
          let fps = max(1, model.cut.fps)
          HStack(spacing: tcSpacing) {
            Text(TimelineEditor.frameClock(liveTime, fps: fps))
              .foregroundStyle(timelineEmpty ? MacTheme.textSecondary : MacTheme.accentText)
            Text("/")
              .foregroundStyle(MacTheme.textMuted)
            Text(TimelineEditor.frameClock(model.cut.videoLength, fps: fps))
              .foregroundStyle(timelineEmpty ? MacTheme.textSecondary : MacTheme.textPrimary)
          }
          .font(.system(size: tcFontSize, weight: .medium).monospacedDigit())
          .lineLimit(1)
          .fixedSize()
          .accessibilityElement(children: .ignore)
          .accessibilityLabel("\(TimelineEditor.clock(liveTime)) / \(TimelineEditor.clock(model.cut.videoLength))")
          .accessibilityValue(String(format: "%.3f", model.cut.videoLength))
          .accessibilityIdentifier("timeline.time")
        }
      }

      if layout.showMeters {
        Button { desktop.showMeters.toggle() } label: {
          MiniMeterBars(active: desktop.showMeters)
        }
        .buttonStyle(.plain)
        .help("Toggle Audio Level Meters")
        .padding(.leading, 4)
      }

      Spacer(minLength: 2)

      // Center: Clean white Play/Pause icon
      HStack(spacing: 2) {
        if layout.showFrameStep {
          transportIcon("backward.frame.fill", help: "Previous Frame (←)") {
            stepFrame(-1)
          }
        }
        let sourcePreviewPlayable = desktop.previewingSourceClip != nil && desktop.previewingSourceClip?.kind != .photo
        let sourcePlaying = sourcePreviewPlayable
          && desktop.sourcePreviewPool.activeClipID == desktop.previewingSourceClip?.id
          && desktop.sourcePreviewPool.isPlaying
        let canPlayTransport = !model.cut.pieces.isEmpty || sourcePreviewPlayable
        let showingPause = sourcePreviewPlayable ? sourcePlaying : model.playing
        Button(action: onPlayPause) {
          Image(systemName: showingPause ? "pause.fill" : "play.fill")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
            .frame(width: MacDesktopPreviewTransportLayout.playButtonWidth, height: 26)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!canPlayTransport)
        .opacity(canPlayTransport ? 1 : 0.35)
        .accessibilityLabel(showingPause ? "Pause" : "Play")
        .accessibilityIdentifier("timeline.play")
        .help("Play / Pause (Space)")

        if layout.showFrameStep {
          transportIcon("forward.frame.fill", help: "Next Frame (→)") {
            stepFrame(1)
          }
        }
      }

      Spacer(minLength: 2)

      // Right: Adaptive utility controls + Ratio + Fullscreen (always fits cleanly with zero right-edge clipping)
      HStack(spacing: layout.compactTimecode ? 4 : 6) {
        if layout.showKeyframes {
          KeyframeButtons(
            model: model,
            panelAllows: keyframePanelAllows,
            buttonSize: MacDesktopPreviewTransportLayout.keyframeButtonWidth
          )
        }

        let canCropSelection: Bool = {
          if let j = model.selectedClipOverlay, model.cut.clipOverlays.indices.contains(j) { return true }
          if let i = model.selected, model.cut.pieces.indices.contains(i), !model.cut.pieces[i].isGap { return true }
          return false
        }()
        if layout.showCrop, let onOpenCrop {
          Button(action: onOpenCrop) {
            Image(systemName: "crop")
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(canCropSelection ? MacTheme.textSecondary : MacTheme.textMuted.opacity(0.45))
              .frame(width: MacDesktopPreviewTransportLayout.utilityButtonWidth, height: 19)
              .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(MacTheme.textMuted.opacity(canCropSelection ? 0.8 : 0.35), lineWidth: 1))
          }
          .buttonStyle(.plain)
          .disabled(!canCropSelection)
          .help(canCropSelection ? "Crop Selected Clip or Overlay" : "Select a Clip or Overlay to Crop")
          .accessibilityLabel("Crop")
          .accessibilityIdentifier("mac.playerCrop")
        }

        if layout.showUtilityToggles {
          Button { desktop.showScopes.toggle() } label: {
            Image(systemName: "waveform.path.ecg")
              .font(.system(size: 10.5, weight: .medium))
              .foregroundStyle(desktop.showScopes ? MacTheme.accentText : MacTheme.textSecondary)
              .frame(width: MacDesktopPreviewTransportLayout.utilityButtonWidth, height: 19)
              .background(desktop.showScopes ? MacTheme.toggleWell : Color.clear, in: RoundedRectangle(cornerRadius: 3))
              .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(desktop.showScopes ? MacTheme.accentText : MacTheme.textMuted.opacity(0.8), lineWidth: 1))
          }
          .buttonStyle(.plain)
          .help("Toggle Live Video Scopes — RGB Parade & Luma Waveform (⌥W)")
          .accessibilityLabel("Video scopes")
          .accessibilityIdentifier("mac.scopesToggle")

          Button { desktop.showSafeZones.toggle() } label: {
            Image(systemName: "iphone")
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(desktop.showSafeZones ? MacTheme.accentText : MacTheme.textSecondary)
              .frame(width: MacDesktopPreviewTransportLayout.utilityButtonWidth, height: 19)
              .background(desktop.showSafeZones ? MacTheme.toggleWell : Color.clear, in: RoundedRectangle(cornerRadius: 3))
              .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(desktop.showSafeZones ? MacTheme.accentText : MacTheme.textMuted.opacity(0.8), lineWidth: 1))
          }
          .buttonStyle(.plain)
          .help("Toggle 9:16 Social Safe-Zone Guides")
        }

        if layout.showZoom {
          Menu {
            ForEach(MacPreviewZoom.allCases, id: \.self) { z in
              Button { desktop.previewZoom = z } label: {
                HStack {
                  Text(z.title)
                  if desktop.previewZoom == z { Image(systemName: "checkmark") }
                }
              }
            }
          } label: {
            Text(desktop.previewZoom.title)
              .font(.system(size: 10, weight: .medium).monospacedDigit())
              .lineLimit(1)
              .truncationMode(.tail)
              .foregroundStyle(MacTheme.textSecondary)
              .padding(.horizontal, 5).frame(height: 19)
              .frame(maxWidth: MacDesktopPreviewTransportLayout.zoomMaxWidth)
              .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(MacTheme.textMuted.opacity(0.8), lineWidth: 1))
          }
          .menuStyle(.button)
          .buttonStyle(.plain)
          .help("Preview Zoom")
        }

        Menu {
          Button {
            model.setDesktopRatio(TimelineEditorModel.originalRatio)
          } label: {
            HStack {
              Text(model.cut.pieces.isEmpty ? "Original (Adapt to first clip)" : "Original")
              if model.desktopCanvasAdapts || model.ratioLit == TimelineEditorModel.originalRatio {
                Image(systemName: "checkmark")
              }
            }
          }
          Divider()
          ForEach(AutoReframe.shapes) { shape in
            Button {
              model.setDesktopRatio(shape.name)
            } label: {
              HStack {
                Text(verbatim: "\(shape.name) (\(shape.width)×\(shape.height))")
                if !model.desktopCanvasAdapts && model.cut.shape.width == shape.width && model.cut.shape.height == shape.height {
                  Image(systemName: "checkmark")
                }
              }
            }
          }
          Divider()
          Button("All Ratio Options…", action: onOpenRatio)
        } label: {
          Text(ratioLabel)
            .font(.system(size: 10, weight: .medium))
            .lineLimit(1)
            .truncationMode(.tail)
            .foregroundStyle(MacTheme.textSecondary)
            .padding(.horizontal, 5).frame(height: 19)
            .frame(maxWidth: layout.compactRatio ? MacDesktopPreviewTransportLayout.compactRatioMaxWidth : MacDesktopPreviewTransportLayout.regularRatioMaxWidth)
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(MacTheme.textMuted.opacity(0.8), lineWidth: 1))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Aspect Ratio: \(rawRatio)")
        .accessibilityIdentifier("mac.preview.ratio")
        .help("Aspect Ratio")

        Button(action: onFullScreen) {
          Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(fullScreenOpens ? MacTheme.textSecondary : MacTheme.textMuted)
            .frame(width: MacDesktopPreviewTransportLayout.fullscreenButtonWidth, height: 22)
        }
        .buttonStyle(.plain)
        .disabled(!fullScreenOpens)
        .accessibilityLabel("Full screen")
        .accessibilityIdentifier("timeline.fullScreen")
        .help("Full Screen Preview (⇧⌘F)")
      }
    }
    .padding(.horizontal, layout.compactTimecode ? 8 : 12)
    .frame(width: width, height: 40)
    .background(MacTheme.panelBg)
  }

  /// The source clip pinned in the player that has a playhead of its own (video or audio), if one is.
  private var pinnedPlayableSource: ImportedClip? {
    guard let src = desktop.previewingSourceClip, src.kind != .photo else { return nil }
    return src
  }

  /// One frame back (-1) or forward (1): the pinned source clip's own playhead while one is showing, else the timeline's.
  private func stepFrame(_ frames: Int) {
    let fps = max(1, model.cut.fps)
    guard let src = pinnedPlayableSource else {
      model.step(Double(frames) / Double(fps))
      return
    }
    let pool = desktop.sourcePreviewPool
    let now: Double = pool.displayTime(for: src.id, fallback: desktop.sourcePreviewSeekTime ?? 0)
    let knownDur: Double = model.cut.sourceLength[src.id] ?? 0
    let dur: Double = pool.activeClipID == src.id && pool.activeDuration > 0 ? pool.activeDuration : knownDur
    let target = MacDesktopPreviewTransportLayout.steppedSourceTime(from: now, frames: frames, fps: fps, duration: dur)
    // (the same two lines a drag of the card's In/Out handle uses: seek the shared player, then publish the time)
    let q = pool.scrub(clip: src, to: target, knownDuration: dur > 0 ? dur : nil, muted: false)
    desktop.sourcePreviewSeekTime = q
  }

  private func transportIcon(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
    let usable = !model.cut.pieces.isEmpty || pinnedPlayableSource != nil
    return Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(MacTheme.textSecondary)
        .frame(width: MacDesktopPreviewTransportLayout.frameStepWidth, height: 24)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!usable)
    .opacity(usable ? 1 : 0.35)
    .help(help)
  }
}

/// Isolated Player header Tasks button: shows live spinning progress for active media imports, Remove BG/feature jobs,
/// and clip preparation, opening the Tasks popover on tap.
private struct MacPlayerHeaderRemoveBGButton: View {
  let store: ProjectStore
  let previewingSource: Bool
  let fallbackTitle: String
  @Binding var showJobs: Bool
  @State private var cutouts = CutoutJobs.shared
  @State private var tasks = EditorTaskCenter.shared
  @State private var analysis = AnalysisRunner.shared

  var body: some View {
    let dir = store.dir
    let clips = store.clips
    let importTotals = previewingSource ? EditorTasksSummary.ImportTotals(count: 0, completed: 0, total: 0) : tasks.importSummary(for: dir)
    let featureCount = previewingSource ? 0 : cutouts.activeRemoveBGJobCount(dir: dir)
    let preparing = previewingSource ? nil : EditorTasksSummary.preparing(
      clips: clips,
      isRunning: analysis.isPreparing(store),
      aiReady: store.aiReadyClipCount,
      aiTotal: store.aiPreparableClips.count
    )
    let label = EditorTasksSummary.headerLabel(imports: importTotals, features: featureCount, preparing: preparing)
    let active = label != nil
    Group {
      if let label {
        Button {
          showJobs.toggle()
        } label: {
          HStack(spacing: 6) {
            ProgressView()
              .controlSize(.mini)
              .tint(MacTheme.accent)
            Text(label)
              .font(.system(size: 12, weight: .medium).monospacedDigit())
              .foregroundStyle(MacTheme.textPrimary)
              .lineLimit(1)
            Image(systemName: showJobs ? "chevron.up" : "chevron.down")
              .font(.system(size: 9, weight: .semibold))
              .foregroundStyle(MacTheme.textSecondary)
          }
          .padding(.horizontal, 6)
          .padding(.vertical, 4)
          .background(showJobs ? MacTheme.controlBg : Color.clear, in: RoundedRectangle(cornerRadius: 5))
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("View active tasks and import progress")
        .accessibilityIdentifier("mac.player.tasksProgress")
      } else {
        Text(fallbackTitle)
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(previewingSource ? MacTheme.accentText : MacTheme.textPrimary)
          .lineLimit(1)
      }
    }
    .onChange(of: active) { _, isActive in
      if !isActive && showJobs { showJobs = false }
    }
  }
}

/// Isolated Player dropdown popover for active imports, Remove BG/feature jobs, and clip preparation (click-outside to
/// dismiss, scrollable, targeted per-task cancel).
private struct MacPlayerRemoveBGJobsOverlay: View {
  let store: ProjectStore
  @Binding var showJobs: Bool
  let onCancelled: () -> Void
  @State private var cutouts = CutoutJobs.shared
  @State private var tasks = EditorTaskCenter.shared
  @State private var analysis = AnalysisRunner.shared

  var body: some View {
    let dir = store.dir
    let clips = store.clips
    let activeImports = tasks.activeImports(for: dir)
    let jobs = cutouts.activeRemoveBGJobs(dir: dir)
    let preparing = EditorTasksSummary.preparing(
      clips: clips,
      isRunning: analysis.isPreparing(store),
      aiReady: store.aiReadyClipCount,
      aiTotal: store.aiPreparableClips.count
    )
    let totalRows = activeImports.count + jobs.count + (preparing != nil ? 1 : 0)
    if totalRows > 0 {
      ZStack(alignment: .topLeading) {
        Color.black.opacity(0.001)
          .contentShape(Rectangle())
          .onTapGesture { showJobs = false }

        ScrollView(.vertical, showsIndicators: totalRows > 4) {
          VStack(alignment: .leading, spacing: 10) {
            ForEach(activeImports) { item in
              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                  VStack(alignment: .leading, spacing: 3) {
                    Text(item.summary)
                      .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                      .foregroundStyle(MacTheme.textPrimary)
                      .lineLimit(1)
                    HStack(spacing: 5) {
                      ProgressView()
                        .controlSize(.mini)
                        .tint(MacTheme.accent)
                      Text(item.detail.map { "\($0)  \(item.percent)%" } ?? "\(item.percent)%")
                        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(MacTheme.textSecondary)
                        .lineLimit(1)
                    }
                  }
                  Spacer(minLength: 4)
                  if tasks.canCancel(item.id) {
                    Button {
                      tasks.cancelImport(item.id)
                    } label: {
                      Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(MacTheme.textSecondary)
                        .frame(width: 20, height: 20)
                        .background(Color.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Cancel \(item.title)")
                  }
                }
                GeometryReader { bar in
                  ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule()
                      .fill(MacTheme.accent)
                      .frame(width: min(bar.size.width, max(3, bar.size.width * CGFloat(item.progress))))
                  }
                }
                .frame(height: 2.5)
              }
            }

            ForEach(jobs) { job in
              let fileName = clips.first(where: { $0.id == job.clip })?.file.lastPathComponent ?? job.clip
              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                  VStack(alignment: .leading, spacing: 3) {
                    Text(fileName)
                      .font(.system(size: 11.5, weight: .medium))
                      .foregroundStyle(MacTheme.textPrimary)
                      .lineLimit(1)
                    HStack(spacing: 5) {
                      if let pct = job.progress {
                        ProgressView()
                          .controlSize(.mini)
                          .tint(MacTheme.accent)
                        Text("\(job.featureName)  \(String(format: "%.1f%%", min(1, max(0, pct)) * 100))")
                          .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                          .foregroundStyle(MacTheme.textSecondary)
                      } else {
                        Image(systemName: "clock")
                          .font(.system(size: 9.5, weight: .medium))
                          .foregroundStyle(MacTheme.textMuted)
                        Text("\(job.featureName)  Waiting…")
                          .font(.system(size: 10.5, weight: .medium))
                          .foregroundStyle(MacTheme.textMuted)
                      }
                    }
                  }
                  Spacer(minLength: 4)
                  Button {
                    cutouts.cancel(jobID: job.id)
                    onCancelled()
                  } label: {
                    Image(systemName: "xmark")
                      .font(.system(size: 10, weight: .semibold))
                      .foregroundStyle(MacTheme.textSecondary)
                      .frame(width: 20, height: 20)
                      .background(Color.white.opacity(0.08), in: Circle())
                  }
                  .buttonStyle(.plain)
                  .help("Cancel \(job.featureName)")
                }
                if let pct = job.progress {
                  GeometryReader { bar in
                    ZStack(alignment: .leading) {
                      Capsule().fill(Color.white.opacity(0.12))
                      Capsule()
                        .fill(MacTheme.accent)
                        .frame(width: min(bar.size.width, max(3, bar.size.width * CGFloat(min(1, max(0, pct))))))
                    }
                  }
                  .frame(height: 2.5)
                }
              }
            }

            if let prep = preparing {
              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                  VStack(alignment: .leading, spacing: 3) {
                    Text(prep.totalCount > 1 ? "Preparing for AI · \(prep.readyCount) of \(prep.totalCount)" : "Preparing for AI")
                      .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                      .foregroundStyle(MacTheme.textPrimary)
                      .lineLimit(1)
                    HStack(spacing: 5) {
                      ProgressView()
                        .controlSize(.mini)
                        .tint(MacTheme.accent)
                      Text(prep.currentFileName.flatMap { f in prep.currentStage.map { "\(f) · \($0)" } } ?? prep.currentStage ?? "Getting clips ready…")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(MacTheme.textSecondary)
                        .lineLimit(1)
                    }
                  }
                  Spacer(minLength: 4)
                  Text("\(Int((prep.progress * 100).rounded()))%")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(MacTheme.textSecondary)
                  Button {
                    analysis.cancelPreparation(for: store)
                  } label: {
                    Image(systemName: "xmark")
                      .font(.system(size: 10, weight: .semibold))
                      .foregroundStyle(MacTheme.textSecondary)
                      .frame(width: 20, height: 20)
                      .background(Color.white.opacity(0.08), in: Circle())
                  }
                  .buttonStyle(.plain)
                  .help("Stop preparing for AI")
                }
                GeometryReader { bar in
                  ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule()
                      .fill(MacTheme.accent)
                      .frame(width: min(bar.size.width, max(3, bar.size.width * CGFloat(prep.progress))))
                  }
                }
                .frame(height: 2.5)
              }
            }
          }
          .padding(.horizontal, 12)
          .padding(.vertical, 10)
        }
        .frame(width: 272)
        .frame(maxHeight: 280)
        .fixedSize(horizontal: false, vertical: true)
        .background(MacTheme.headerBg.opacity(0.98), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
        .padding(.leading, 10)
        .padding(.top, MacTheme.headerHeight + 4)
        .accessibilityIdentifier("mac.player.tasksPopover")
      }
    }
  }
}

/// Subtle horizontal level-meter icon beside the Player timecode.
private struct MiniMeterBars: View {
  let active: Bool
  var body: some View {
    VStack(spacing: 2) {
      ForEach(0..<4, id: \.self) { _ in
        HStack(spacing: 1.5) {
          ForEach(0..<2, id: \.self) { _ in
            Rectangle()
              .fill(active ? MacTheme.accent : MacTheme.textMuted.opacity(0.45))
              .frame(width: 7, height: 1.5)
          }
        }
      }
    }
    .frame(width: MacDesktopPreviewTransportLayout.meterTargetWidth, height: 16)
    .contentShape(Rectangle())
  }
}

// MARK: - Floating Desktop Voiceover Recorder HUD (Anchored Above Player Transport Bar)

private struct MacDesktopVoiceoverPrompter: View {
  let recording: Bool
  let hide: () -> Void
  @State private var startedAt: Date? = nil
  @State private var run: TeleprompterCard.Run? = nil

  var body: some View {
    TeleprompterCard(recordingStart: startedAt, hide: hide, run: $run)
      .onChange(of: recording, initial: true) { _, rec in
        if rec {
          if startedAt == nil { startedAt = Date(); run = nil }
        } else {
          startedAt = nil
          run = nil
        }
      }
  }
}

struct MacVoiceoverHUD: View {
  let model: TimelineEditorModel
  @Bindable var desktop: MacEditorState

  private enum Phase: Equatable {
    case idle
    case counting(Int)
    case recording
  }

  @State private var phase: Phase = .idle
  @State private var hasTake = false
  @State private var level: Float = 0
  @State private var countdownTask: Task<Void, Never>?
  @State private var availableInputs: [AVAudioSessionPortDescription] = []
  private let meterTimer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

  private var selectedInputPort: AVAudioSessionPortDescription? {
    if let uid = desktop.voiceoverPreferredInputUID,
       let match = availableInputs.first(where: { $0.uid == uid }) {
      return match
    }
    return AVAudioSession.sharedInstance().currentRoute.inputs.first ?? availableInputs.first
  }

  private var inputDeviceName: String {
    selectedInputPort?.portName ?? "Default Microphone"
  }

  private var formattedClock: String {
    let sec = phase == .recording ? model.recordedSeconds : 0
    let mins = Int(sec) / 60
    let s = Int(sec) % 60
    let frames = Int((sec - floor(sec)) * Double(max(1, model.cut.fps)))
    return String(format: "%02d:%02d:%02d", mins, s, frames)
  }

  private var statusLine: String {
    switch phase {
    case .idle: return hasTake ? "Take saved to timeline" : "Recording not started"
    case .counting(let n): return "Starting in \(n)…"
    case .recording: return "Recording voiceover…"
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      // Top header: Record + Close
      HStack(spacing: 6) {
        Text("Record")
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(MacTheme.textPrimary)

        Spacer(minLength: 4)

        Button {
          withAnimation(.snappy(duration: 0.16)) { desktop.showVoiceoverTeleprompter.toggle() }
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "text.alignleft")
              .font(.system(size: 10, weight: .semibold))
            Text("Prompter")
              .font(.system(size: 10, weight: .semibold))
          }
          .foregroundStyle(desktop.showVoiceoverTeleprompter ? MacTheme.accentForeground : MacTheme.textSecondary)
          .padding(.horizontal, 7).frame(height: 22)
          .background(desktop.showVoiceoverTeleprompter ? MacTheme.accent : MacTheme.controlBg, in: Capsule())
        }
        .buttonStyle(.plain)
        .help("Toggle Floating Teleprompter")

        if hasTake && phase == .idle {
          Button {
            model.deleteTake()
            hasTake = false
          } label: {
            Image(systemName: "arrow.uturn.backward")
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(MacTheme.textSecondary)
              .frame(width: 22, height: 22)
              .background(MacTheme.controlBg, in: Circle())
          }
          .buttonStyle(.plain)
          .help("Discard Last Take")
        }

        Button {
          closeHUD()
        } label: {
          Image(systemName: "xmark")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 20, height: 20)
            .background(MacTheme.controlBg, in: Circle())
        }
        .buttonStyle(.plain)
        .help("Close Voiceover Recorder")
      }

      // Red Record Button + Monospace 00:00:00 Clock + Status
      HStack(spacing: 12) {
        Button {
          toggleRecord()
        } label: {
          ZStack {
            Circle()
              .strokeBorder(Color.white.opacity(0.65), lineWidth: 2)
            switch phase {
            case .idle:
              Circle()
                .fill(Color(red: 0.90, green: 0.18, blue: 0.18))
                .padding(3.5)
            case .counting(let n):
              Circle()
                .fill(MacTheme.toggleWell)
                .padding(3.5)
              Text("\(n)")
                .font(.system(size: 15, weight: .bold).monospacedDigit())
                .foregroundStyle(MacTheme.accentText)
            case .recording:
              Circle()
                .fill(Color(red: 0.90, green: 0.18, blue: 0.18))
                .padding(3.5)
              RoundedRectangle(cornerRadius: 2.5)
                .fill(.white)
                .frame(width: 12, height: 12)
            }
          }
          .frame(width: 38, height: 38)
        }
        .buttonStyle(.plain)
        .disabled(model.cut.pieces.isEmpty && phase == .idle)
        .help(phase == .recording ? "Stop Recording" : phase == .idle ? "Start 3-2-1 Countdown & Record" : "Cancel Countdown")
        .accessibilityIdentifier("mac.voiceoverRecordButton")

        VStack(alignment: .leading, spacing: 2) {
          let recordingRed = Color(UIColor { $0.userInterfaceStyle == .light
            ? UIColor(red: 0.72, green: 0.11, blue: 0.11, alpha: 1)
            : UIColor(red: 0.98, green: 0.38, blue: 0.38, alpha: 1) })
          Text(formattedClock)
            .font(.system(size: 14, weight: .bold).monospacedDigit())
            .foregroundStyle(phase == .recording ? recordingRed : MacTheme.textPrimary)
          Text(statusLine)
            .font(.system(size: 10.5))
            .foregroundStyle(MacTheme.textSecondary)
        }
        Spacer(minLength: 0)
      }

      // Live 24-segment green/yellow/red input VU meter bar (responds both pre-record and while recording)
      HStack(spacing: 2) {
        ForEach(0..<24, id: \.self) { idx in
          let threshold = Float(idx) / 24.0
          let lit = level > threshold && (phase == .recording || level > 0.01)
          let barColor: Color = idx >= 20
            ? Color(red: 0.96, green: 0.34, blue: 0.34)
            : idx >= 16 ? Color(red: 0.96, green: 0.78, blue: 0.26) : Color(red: 0.22, green: 0.78, blue: 0.56)
          let inactiveFill = Color(uiColor: UIColor { tc in
            tc.userInterfaceStyle == .dark
              ? UIColor.white.withAlphaComponent(0.11)
              : UIColor.black.withAlphaComponent(0.14)
          })
          RoundedRectangle(cornerRadius: 1)
            .fill(lit ? barColor : inactiveFill)
            .frame(maxWidth: .infinity)
            .frame(height: 11)
        }
      }
      .padding(.horizontal, 6)
      .padding(.vertical, 5)
      .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 5))

      // Input device picker + Microphone connected status
      VStack(alignment: .leading, spacing: 4) {
        Text("Input device")
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(MacTheme.textSecondary)

        Menu {
          if availableInputs.isEmpty {
            Text("Default System Microphone")
          } else {
            ForEach(availableInputs, id: \.uid) { port in
              Button {
                desktop.voiceoverPreferredInputUID = port.uid
                try? AVAudioSession.sharedInstance().setPreferredInput(port)
              } label: {
                HStack {
                  Text(port.portName)
                  if selectedInputPort?.uid == port.uid {
                    Image(systemName: "checkmark")
                  }
                }
              }
            }
          }
          Divider()
          Button("Refresh Microphones") { refreshInputs() }
        } label: {
          HStack(spacing: 6) {
            Text(inputDeviceName)
              .font(.system(size: 11))
              .foregroundStyle(MacTheme.textPrimary)
              .lineLimit(1)
            Spacer(minLength: 4)
            Image(systemName: "chevron.down")
              .font(.system(size: 9, weight: .semibold))
              .foregroundStyle(MacTheme.textMuted)
          }
          .padding(.horizontal, 9)
          .frame(height: 26)
          .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 5))
          .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)

        Text(availableInputs.isEmpty ? "System microphone ready" : "Microphone connected")
          .font(.system(size: 9.5))
          .foregroundStyle(MacTheme.textMuted)
      }

      // Input gain slider (applied during capture to the recorded audio stream)
      HStack(spacing: 8) {
        Text("Input gain")
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(MacTheme.textSecondary)
          .frame(width: 60, alignment: .leading)
        InspectorSlider(value: $desktop.voiceoverInputGain, range: 0.1...1.5, tint: MacTheme.accent)
          .onChange(of: desktop.voiceoverInputGain) { _, nextGain in
            model.setLiveVoiceoverInputGain(nextGain)
          }
        InspectorValuePill(
          value: $desktop.voiceoverInputGain,
          range: 0.1...1.5,
          displayScale: 100,
          formatted: "\(Int((desktop.voiceoverInputGain * 100).rounded()))%"
        )
      }

      Divider().overlay(MacTheme.hairline)

      VStack(alignment: .leading, spacing: 8) {
        recordOptionCheckbox(
          title: "Echo reduction",
          subtitle: "Turn on to avoid echo from the speaker",
          isOn: $desktop.voiceoverEchoReduction
        )
        recordOptionCheckbox(
          title: "Mute project",
          subtitle: "Sounds in all clips will be turned off while recording",
          isOn: Binding(
            get: { desktop.muteProjectWhileRecording },
            set: { on in
              desktop.muteProjectWhileRecording = on
              if phase == .recording { model.player.isMuted = on }
            }
          )
        )
        recordOptionCheckbox(
          title: "Enhance voice",
          subtitle: "Automatically clean background noise on recorded takes",
          isOn: $desktop.voiceoverAutoEnhance
        )
      }
    }
    .padding(14)
    .frame(width: 288)
    .background(MacTheme.headerBg.opacity(0.98), in: RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(phase == .recording ? Color(red: 0.95, green: 0.32, blue: 0.32).opacity(0.85) : Color.white.opacity(0.12), lineWidth: 1))
    .shadow(color: .black.opacity(0.55), radius: 14, y: 5)
    .onAppear {
      refreshInputs()
      model.setLiveVoiceoverInputGain(desktop.voiceoverInputGain)
      model.startVoiceoverMonitorIfPermitted(
        preferredInputUID: desktop.voiceoverPreferredInputUID,
        echoReduction: desktop.voiceoverEchoReduction,
        inputGain: desktop.voiceoverInputGain
      )
    }
    .onReceive(meterTimer) { _ in
      if phase == .recording {
        level = model.recordLevel()
      } else {
        level = model.monitorVoiceoverLevel()
      }
    }
    .onChange(of: model.recordingFrom) { _, from in
      if from != nil {
        phase = .recording
      } else if phase == .recording {
        phase = .idle
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { _ in
      refreshInputs()
    }
    .onDisappear {
      countdownTask?.cancel()
      if model.recordingFrom != nil {
        _ = model.stopRecording()
      }
      model.stopVoiceoverMonitor()
    }
  }

  private func recordOptionCheckbox(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
    Button {
      isOn.wrappedValue.toggle()
    } label: {
      HStack(alignment: .top, spacing: 7) {
        Image(systemName: isOn.wrappedValue ? "checkmark.square.fill" : "square")
          .font(.system(size: 12.5))
          .foregroundStyle(isOn.wrappedValue ? MacTheme.accentText : MacTheme.textMuted)
          .padding(.top, 1)
        VStack(alignment: .leading, spacing: 1.5) {
          Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
          Text(subtitle)
            .font(.system(size: 9.5))
            .foregroundStyle(MacTheme.textMuted)
            .fixedSize(horizontal: false, vertical: true)
        }
        Spacer(minLength: 0)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private func refreshInputs() {
    availableInputs = AVAudioSession.sharedInstance().availableInputs ?? []
  }

  private func toggleRecord() {
    switch phase {
    case .idle:
      phase = .counting(3)
      countdownTask = Task {
        for n in (1...3).reversed() {
          phase = .counting(n)
          try? await Task.sleep(for: .seconds(1))
          guard !Task.isCancelled else { return }
        }
        phase = .idle
        await model.startRecording(
          muteProject: desktop.muteProjectWhileRecording,
          echoReduction: desktop.voiceoverEchoReduction,
          preferredInputUID: desktop.voiceoverPreferredInputUID,
          inputGain: desktop.voiceoverInputGain,
          autoEnhance: desktop.voiceoverAutoEnhance
        )
      }
    case .counting:
      countdownTask?.cancel()
      countdownTask = nil
      phase = .idle
    case .recording:
      let kept = model.stopRecording()
      phase = .idle
      level = 0
      if kept {
        hasTake = true
        model.noteRecordingSaved()
      }
    }
  }

  private func closeHUD() {
    countdownTask?.cancel()
    countdownTask = nil
    if phase == .recording || model.recordingFrom != nil {
      let kept = model.stopRecording()
      if kept { model.noteRecordingSaved() }
    }
    phase = .idle
    desktop.showVoiceoverHUD = false
  }
}

// MARK: - Live Video Scopes HUD (Color Oscilloscope: RGB Parade, Rec.709 Luma Waveform & Vectorscope)

struct VideoScopeSnapshot: Sendable {
  let parade: CGImage
  let waveform: CGImage
  let vectorscope: CGImage
  let peakIRE: Int
  let avgIRE: Int
  let clippedHighPct: Double

  nonisolated static func analyze(_ cg: CGImage) -> VideoScopeSnapshot? {
    let srcW = 96, srcH = 64
    var pixels = [UInt8](repeating: 0, count: srcW * srcH * 4)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    guard let ctx = CGContext(
      data: &pixels,
      width: srcW,
      height: srcH,
      bitsPerComponent: 8,
      bytesPerRow: srcW * 4,
      space: colorSpace,
      bitmapInfo: bitmapInfo
    ) else { return nil }
    ctx.interpolationQuality = .low
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: srcW, height: srcH))

    let bins = 64
    let paradeColsPerChan = 48
    let paradeW = paradeColsPerChan * 3
    let vecSize = 64
    var rHist = [Int](repeating: 0, count: paradeColsPerChan * bins)
    var gHist = [Int](repeating: 0, count: paradeColsPerChan * bins)
    var bHist = [Int](repeating: 0, count: paradeColsPerChan * bins)
    var yHist = [Int](repeating: 0, count: srcW * bins)
    var vecCount = [Int](repeating: 0, count: vecSize * vecSize)
    var vecR = [Int](repeating: 0, count: vecSize * vecSize)
    var vecG = [Int](repeating: 0, count: vecSize * vecSize)
    var vecB = [Int](repeating: 0, count: vecSize * vecSize)

    var lumaSum = 0.0
    var maxLuma = 0.0
    var clippedCount = 0
    let totalPx = srcW * srcH

    for y in 0..<srcH {
      let rowBase = y * srcW * 4
      for x in 0..<srcW {
        let p = rowBase + x * 4
        let r = Double(pixels[p])
        let g = Double(pixels[p + 1])
        let b = Double(pixels[p + 2])
        if pixels[p] >= 252 || pixels[p + 1] >= 252 || pixels[p + 2] >= 252 {
          clippedCount += 1
        }
        let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
        lumaSum += luma
        if luma > maxLuma { maxLuma = luma }

        let pCol = x / 2 // 96 -> 48 columns
        let rBin = min(bins - 1, max(0, Int((r / 255.0 * Double(bins - 1)).rounded())))
        let gBin = min(bins - 1, max(0, Int((g / 255.0 * Double(bins - 1)).rounded())))
        let bBin = min(bins - 1, max(0, Int((b / 255.0 * Double(bins - 1)).rounded())))
        let yBin = min(bins - 1, max(0, Int((luma / 255.0 * Double(bins - 1)).rounded())))

        rHist[rBin * paradeColsPerChan + pCol] &+= 1
        gHist[gBin * paradeColsPerChan + pCol] &+= 1
        bHist[bBin * paradeColsPerChan + pCol] &+= 1
        yHist[yBin * srcW + x] &+= 1

        // Rec.709 Cb / Cr chroma plot for Vectorscope (-0.5...0.5 -> 0...63)
        let rn = r / 255.0, gn = g / 255.0, bn = b / 255.0
        let cb = -0.1146 * rn - 0.3854 * gn + 0.5 * bn
        let cr = 0.5 * rn - 0.4542 * gn - 0.0458 * bn
        let vx = min(vecSize - 1, max(0, Int(((cb + 0.5) * Double(vecSize - 1)).rounded())))
        let vy = min(vecSize - 1, max(0, Int(((0.5 - cr) * Double(vecSize - 1)).rounded())))
        let vi = vy * vecSize + vx
        vecCount[vi] &+= 1
        vecR[vi] &+= Int(pixels[p])
        vecG[vi] &+= Int(pixels[p + 1])
        vecB[vi] &+= Int(pixels[p + 2])
      }
    }

    let normDenomParade = Double(max(4, srcH / 3))
    var paradeBytes = [UInt8](repeating: 0, count: paradeW * bins * 4)
    for bin in 0..<bins {
      let outY = (bins - 1 - bin)
      for c in 0..<paradeColsPerChan {
        let rVal = rHist[bin * paradeColsPerChan + c]
        if rVal > 0 {
          let t = min(1.0, pow(Double(rVal) / normDenomParade, 0.48))
          let o = (outY * paradeW + c) * 4
          paradeBytes[o] = UInt8(min(255, Int((90 + 165 * t).rounded())))
          paradeBytes[o + 1] = UInt8(min(255, Int((28 + 90 * t * t).rounded())))
          paradeBytes[o + 2] = UInt8(min(255, Int((32 + 80 * t * t).rounded())))
          paradeBytes[o + 3] = UInt8(min(255, Int((120 + 135 * t).rounded())))
        }
        let gVal = gHist[bin * paradeColsPerChan + c]
        if gVal > 0 {
          let t = min(1.0, pow(Double(gVal) / normDenomParade, 0.48))
          let o = (outY * paradeW + paradeColsPerChan + c) * 4
          paradeBytes[o] = UInt8(min(255, Int((24 + 95 * t * t).rounded())))
          paradeBytes[o + 1] = UInt8(min(255, Int((90 + 165 * t).rounded())))
          paradeBytes[o + 2] = UInt8(min(255, Int((40 + 95 * t * t).rounded())))
          paradeBytes[o + 3] = UInt8(min(255, Int((120 + 135 * t).rounded())))
        }
        let bVal = bHist[bin * paradeColsPerChan + c]
        if bVal > 0 {
          let t = min(1.0, pow(Double(bVal) / normDenomParade, 0.48))
          let o = (outY * paradeW + paradeColsPerChan * 2 + c) * 4
          paradeBytes[o] = UInt8(min(255, Int((36 + 95 * t * t).rounded())))
          paradeBytes[o + 1] = UInt8(min(255, Int((70 + 130 * t).rounded())))
          paradeBytes[o + 2] = UInt8(min(255, Int((110 + 145 * t).rounded())))
          paradeBytes[o + 3] = UInt8(min(255, Int((130 + 125 * t).rounded())))
        }
      }
    }

    let normDenomWave = Double(max(3, srcH / 5))
    var waveBytes = [UInt8](repeating: 0, count: srcW * bins * 4)
    for bin in 0..<bins {
      let outY = (bins - 1 - bin)
      for x in 0..<srcW {
        let v = yHist[bin * srcW + x]
        if v > 0 {
          let t = min(1.0, pow(Double(v) / normDenomWave, 0.48))
          let o = (outY * srcW + x) * 4
          waveBytes[o] = UInt8(min(255, Int((45 + 175 * t * t).rounded())))
          waveBytes[o + 1] = UInt8(min(255, Int((130 + 120 * t).rounded())))
          waveBytes[o + 2] = UInt8(min(255, Int((145 + 110 * t).rounded())))
          waveBytes[o + 3] = UInt8(min(255, Int((125 + 130 * t).rounded())))
        }
      }
    }

    var vecBytes = [UInt8](repeating: 0, count: vecSize * vecSize * 4)
    for i in 0..<(vecSize * vecSize) {
      let cnt = vecCount[i]
      guard cnt > 0 else { continue }
      let t = min(1.0, pow(Double(cnt) / 14.0, 0.45))
      let o = i * 4
      let avgR = Double(vecR[i]) / Double(cnt)
      let avgG = Double(vecG[i]) / Double(cnt)
      let avgB = Double(vecB[i]) / Double(cnt)
      vecBytes[o] = UInt8(min(255, Int((avgR * 0.65 + 255 * 0.35 * t).rounded())))
      vecBytes[o + 1] = UInt8(min(255, Int((avgG * 0.65 + 255 * 0.35 * t).rounded())))
      vecBytes[o + 2] = UInt8(min(255, Int((avgB * 0.65 + 255 * 0.35 * t).rounded())))
      vecBytes[o + 3] = UInt8(min(255, Int((120 + 135 * t).rounded())))
    }

    guard let paradeImg = makeImage(bytes: paradeBytes, width: paradeW, height: bins, space: colorSpace, info: bitmapInfo),
          let waveImg = makeImage(bytes: waveBytes, width: srcW, height: bins, space: colorSpace, info: bitmapInfo),
          let vecImg = makeImage(bytes: vecBytes, width: vecSize, height: vecSize, space: colorSpace, info: bitmapInfo) else {
      return nil
    }

    let peakIRE = Int((maxLuma / 255.0 * 100.0).rounded())
    let avgIRE = Int(((lumaSum / Double(max(1, totalPx))) / 255.0 * 100.0).rounded())
    let clippedPct = (Double(clippedCount) / Double(max(1, totalPx))) * 100.0
    return VideoScopeSnapshot(
      parade: paradeImg,
      waveform: waveImg,
      vectorscope: vecImg,
      peakIRE: min(100, max(0, peakIRE)),
      avgIRE: min(100, max(0, avgIRE)),
      clippedHighPct: clippedPct
    )
  }

  nonisolated private static func makeImage(
    bytes: [UInt8],
    width: Int,
    height: Int,
    space: CGColorSpace,
    info: UInt32
  ) -> CGImage? {
    let data = Data(bytes) as CFData
    guard let provider = CGDataProvider(data: data) else { return nil }
    return CGImage(
      width: width,
      height: height,
      bitsPerComponent: 8,
      bitsPerPixel: 32,
      bytesPerRow: width * 4,
      space: space,
      bitmapInfo: CGBitmapInfo(rawValue: info),
      provider: provider,
      decode: nil,
      shouldInterpolate: true,
      intent: .defaultIntent
    )
  }
}

struct MacVideoScopesOverlay: View {
  let model: TimelineEditorModel
  @Bindable var desktop: MacEditorState
  var stageSize: CGSize = .zero

  @State private var snapshot: VideoScopeSnapshot?
  @State private var dragOffset: CGSize = .zero
  @State private var dragBase: CGSize = .zero
  @State private var dragging = false
  @State private var hoverPoint: CGPoint?

  private var cardWidth: CGFloat {
    let preferred: CGFloat = desktop.scopeMode == .oscilloscope ? 448 : (desktop.scopeMode == .vectorscope ? 168 : 246)
    guard stageSize.width > 0 else { return preferred }
    return min(preferred, max(168, stageSize.width - 20))
  }
  private let plotHeight: CGFloat = 112
  private var cardHeight: CGFloat { 24 + 1 + plotHeight }

  private func clampedOffset(_ proposed: CGSize) -> CGSize {
    guard stageSize.width > 0 && stageSize.height > 0 else { return proposed }
    let maxX = max(0, stageSize.width - cardWidth - 20)
    let maxY = max(0, stageSize.height - cardHeight - 20)
    return CGSize(
      width: min(maxX, max(0, proposed.width)),
      height: min(maxY, max(0, proposed.height))
    )
  }

  var body: some View {
    VStack(spacing: 0) {
      // Top studio bar: All | Parade | Luma | Vector switcher + IRE stats + close button
      HStack(spacing: 5) {
        HStack(spacing: 2) {
          ForEach(MacScopeMode.allCases) { mode in
            let on = desktop.scopeMode == mode
            Button { desktop.scopeMode = mode } label: {
              Text(mode.shortTitle)
                .font(.system(size: 9.5, weight: on ? .semibold : .medium))
                .foregroundStyle(on ? VA.gold : Color.white.opacity(0.75))
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(on ? Color.white.opacity(0.16) : Color.clear, in: RoundedRectangle(cornerRadius: 3.5))
            }
            .buttonStyle(.plain)
          }
        }
        .padding(1.5)
        .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 4.5))

        Spacer(minLength: 2)

        if let s = snapshot {
          HStack(spacing: 4) {
            if s.clippedHighPct >= 1.0 {
              Circle()
                .fill(Color(red: 1.0, green: 0.34, blue: 0.34))
                .frame(width: 5.5, height: 5.5)
                .help(String(format: "Highlight clipping: %.1f%%", s.clippedHighPct))
            }
            Text("Pk \(s.peakIRE) · Avg \(s.avgIRE)")
              .font(.system(size: 9, weight: .medium).monospacedDigit())
              .foregroundStyle(Color.white.opacity(0.65))
          }
        }

        Button { desktop.showScopes = false } label: {
          Image(systemName: "xmark")
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(Color.white.opacity(0.72))
            .frame(width: 16, height: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Close Color Oscilloscope (⌥W)")
      }
      .padding(.horizontal, 7)
      .frame(height: 24)
      .background(Color.white.opacity(0.04))
      .gesture(
        DragGesture(minimumDistance: 2)
          .onChanged { g in
            if !dragging { dragging = true; dragBase = dragOffset }
            dragOffset = clampedOffset(CGSize(width: dragBase.width + g.translation.width, height: dragBase.height + g.translation.height))
          }
          .onEnded { _ in dragging = false }
      )

      Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)

      // Scope trace stage with 0..1023 10-bit scale graticules + interactive hover value reticle
      Group {
        if desktop.scopeMode == .oscilloscope {
          HStack(spacing: 1) {
            tracePlot(image: snapshot?.parade, showChannels: true)
            Rectangle().fill(Color.white.opacity(0.10)).frame(width: 1)
            tracePlot(image: snapshot?.waveform, showChannels: false)
            Rectangle().fill(Color.white.opacity(0.10)).frame(width: 1)
            vectorscopePlot(image: snapshot?.vectorscope)
              .frame(width: 112)
          }
        } else if desktop.scopeMode == .vectorscope {
          vectorscopePlot(image: snapshot?.vectorscope)
        } else {
          tracePlot(
            image: desktop.scopeMode == .rgbParade ? snapshot?.parade : snapshot?.waveform,
            showChannels: desktop.scopeMode == .rgbParade
          )
        }
      }
      .frame(height: plotHeight)
    }
    .frame(width: cardWidth)
    .background(Color(red: 0.08, green: 0.085, blue: 0.095).opacity(0.92), in: RoundedRectangle(cornerRadius: 7))
    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
    .shadow(color: .black.opacity(0.42), radius: 8, y: 3)
    .offset(clampedOffset(dragOffset))
    .onChange(of: stageSize) { _, _ in dragOffset = clampedOffset(dragOffset) }
    .onChange(of: desktop.scopeMode) { _, _ in dragOffset = clampedOffset(dragOffset) }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("mac.videoScopes")
    .task {
      var lastKey = ""
      while !Task.isCancelled {
        if model.cut.pieces.isEmpty {
          snapshot = nil
          try? await Task.sleep(for: .milliseconds(250))
          continue
        }
        let sampleT = (desktop.skimEnabled ? desktop.skimTime : nil) ?? model.time
        let bucket = Int((sampleT * (model.playing ? 10.0 : 25.0)).rounded())
        let key = "\(bucket)|\(model.scopeRevision)|\(model.playing)"
        if key != lastKey {
          lastKey = key
          if let cg = await model.scopeFrame(at: sampleT, size: CGSize(width: 144, height: 96)) {
            let next = await Task.detached(priority: .utility) {
              VideoScopeSnapshot.analyze(cg)
            }.value
            if !Task.isCancelled, let next {
              snapshot = next
            }
          }
        }
        try? await Task.sleep(for: .milliseconds(model.playing ? 115 : 140))
      }
    }
  }

  private func tracePlot(image: CGImage?, showChannels: Bool) -> some View {
    ZStack(alignment: .topLeading) {
      Color(red: 0.035, green: 0.04, blue: 0.048)

      if let cg = image {
        Image(decorative: cg, scale: 1.0)
          .resizable()
          .interpolation(.medium)
          .padding(.leading, 24)
          .padding(.trailing, 4)
          .padding(.vertical, 5)
      } else {
        Text(model.cut.pieces.isEmpty ? "No media" : "Sampling…")
          .font(.system(size: 9.5))
          .foregroundStyle(Color.white.opacity(0.72))
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }

      Canvas { ctx, size in
        let plotLeft: CGFloat = 24
        let plotRight = size.width - 4
        let topPad: CGFloat = 5
        let innerH = max(1, size.height - 10)
        for pct in [0, 25, 50, 75, 100] {
          let y = topPad + innerH * CGFloat(100 - pct) / 100.0
          var line = Path()
          line.move(to: CGPoint(x: plotLeft, y: y))
          line.addLine(to: CGPoint(x: plotRight, y: y))
          let major = pct == 0 || pct == 50 || pct == 100
          ctx.stroke(
            line,
            with: .color(.white.opacity(major ? 0.16 : 0.08)),
            style: StrokeStyle(lineWidth: 0.75, dash: major ? [] : [2, 2])
          )
        }
        if showChannels {
          let w = plotRight - plotLeft
          for ch in 1...2 {
            let x = plotLeft + w * CGFloat(ch) / 3.0
            var div = Path()
            div.move(to: CGPoint(x: x, y: topPad))
            div.addLine(to: CGPoint(x: x, y: topPad + innerH))
            ctx.stroke(div, with: .color(.white.opacity(0.10)), lineWidth: 0.75)
          }
        }
        if let hp = hoverPoint, hp.y >= topPad, hp.y <= topPad + innerH {
          var reticle = Path()
          reticle.move(to: CGPoint(x: plotLeft, y: hp.y))
          reticle.addLine(to: CGPoint(x: plotRight, y: hp.y))
          ctx.stroke(reticle, with: .color(.white.opacity(0.55)), lineWidth: 0.85)
        }
      }
      .allowsHitTesting(false)

      VStack(alignment: .leading) {
        Text("1023")
        Spacer()
        Text("512")
        Spacer()
        Text("0")
      }
      .font(.system(size: 7, weight: .medium).monospacedDigit())
      .foregroundStyle(Color.white.opacity(0.40))
      .padding(.leading, 3)
      .padding(.vertical, 3)
      .allowsHitTesting(false)

      if let hp = hoverPoint {
        let topPad: CGFloat = 5
        let innerH = max(1, plotHeight - 10)
        let norm = min(1.0, max(0.0, 1.0 - Double((hp.y - topPad) / innerH)))
        let codeVal = Int((norm * 1023.0).rounded())
        Text("\(codeVal)")
          .font(.system(size: 8, weight: .bold).monospacedDigit())
          .foregroundStyle(.white)
          .padding(.horizontal, 4).padding(.vertical, 1)
          .background(Color.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 3))
          .offset(x: 26, y: min(plotHeight - 16, max(2, hp.y + 3)))
          .allowsHitTesting(false)
      }
    }
    .onContinuousHover { phase in
      switch phase {
      case .active(let pt): hoverPoint = pt
      case .ended: hoverPoint = nil
      }
    }
  }

  private func vectorscopePlot(image: CGImage?) -> some View {
    ZStack {
      Color(red: 0.035, green: 0.04, blue: 0.048)
      Canvas { ctx, size in
        let side = min(size.width, size.height) - 10
        let cx = size.width / 2, cy = size.height / 2, r = side / 2
        ctx.stroke(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: side, height: side)),
                   with: .color(.white.opacity(0.18)), lineWidth: 0.8)
        ctx.stroke(Path(ellipseIn: CGRect(x: cx - r * 0.5, y: cy - r * 0.5, width: side * 0.5, height: side * 0.5)),
                   with: .color(.white.opacity(0.09)), style: StrokeStyle(lineWidth: 0.7, dash: [2, 2]))
        var cross = Path()
        cross.move(to: CGPoint(x: cx - r, y: cy)); cross.addLine(to: CGPoint(x: cx + r, y: cy))
        cross.move(to: CGPoint(x: cx, y: cy - r)); cross.addLine(to: CGPoint(x: cx, y: cy + r))
        ctx.stroke(cross, with: .color(.white.opacity(0.12)), lineWidth: 0.7)
        // Rec.709 I-axis skin-tone line (~123° upper-left)
        var skin = Path()
        skin.move(to: CGPoint(x: cx, y: cy))
        skin.addLine(to: CGPoint(x: cx - r * 0.54, y: cy - r * 0.84))
        ctx.stroke(skin, with: .color(Color(red: 0.96, green: 0.76, blue: 0.48).opacity(0.45)), lineWidth: 0.9)
      }
      .allowsHitTesting(false)

      if let cg = image {
        Image(decorative: cg, scale: 1.0)
          .resizable()
          .interpolation(.medium)
          .aspectRatio(1, contentMode: .fit)
          .padding(5)
          .clipShape(Circle())
      }
    }
  }
}

// MARK: - Interactive Yellow Motion Tracking Target Box Overlay

struct MacMotionTrackBoxOverlay: View {
  @Binding var box: CGRect
  let aspect: CGFloat

  @State private var moveStart: CGRect?
  @State private var resizeStart: CGRect?

  var body: some View {
    GeometryReader { geo in
      let fitted = fittedVideoRect(in: geo.size, aspect: aspect)
      let bx = fitted.minX + box.minX * fitted.width
      let by = fitted.minY + box.minY * fitted.height
      let bw = max(28, box.width * fitted.width)
      let bh = max(28, box.height * fitted.height)
      let trackYellow = Color(red: 0.98, green: 0.82, blue: 0.20)

      ZStack(alignment: .topLeading) {
        ZStack {
          Rectangle()
            .fill(trackYellow.opacity(0.08))
          Rectangle()
            .strokeBorder(trackYellow, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
          Path { p in
            p.move(to: CGPoint(x: bw / 2 - 7, y: bh / 2))
            p.addLine(to: CGPoint(x: bw / 2 + 7, y: bh / 2))
            p.move(to: CGPoint(x: bw / 2, y: bh / 2 - 7))
            p.addLine(to: CGPoint(x: bw / 2, y: bh / 2 + 7))
          }
          .stroke(trackYellow, lineWidth: 1.3)
        }
        .frame(width: bw, height: bh)
        .contentShape(Rectangle())
        .macCursor(.openHand)
        .gesture(
          DragGesture(minimumDistance: 1)
            .onChanged { g in
              let base = moveStart ?? box
              if moveStart == nil { moveStart = base }
              let dx = g.translation.width / max(1, fitted.width)
              let dy = g.translation.height / max(1, fitted.height)
              let nx = min(1.0 - base.width, max(0.0, base.minX + dx))
              let ny = min(1.0 - base.height, max(0.0, base.minY + dy))
              box = CGRect(x: nx, y: ny, width: base.width, height: base.height)
            }
            .onEnded { _ in moveStart = nil }
        )
        .overlay(alignment: .topLeading) { cornerHandle(color: trackYellow, dxSign: -1, dySign: -1, fitted: fitted) }
        .overlay(alignment: .topTrailing) { cornerHandle(color: trackYellow, dxSign: 1, dySign: -1, fitted: fitted) }
        .overlay(alignment: .bottomLeading) { cornerHandle(color: trackYellow, dxSign: -1, dySign: 1, fitted: fitted) }
        .overlay(alignment: .bottomTrailing) { cornerHandle(color: trackYellow, dxSign: 1, dySign: 1, fitted: fitted) }
        .offset(x: bx, y: by)
      }
      .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
    }
  }

  private func cornerHandle(color: Color, dxSign: CGFloat, dySign: CGFloat, fitted: CGRect) -> some View {
    Circle()
      .fill(color)
      .frame(width: 9, height: 9)
      .overlay(Circle().strokeBorder(Color.black.opacity(0.65), lineWidth: 1))
      .frame(width: 18, height: 18)
      .contentShape(Rectangle())
      .offset(x: dxSign * 4.5, y: dySign * 4.5)
      .highPriorityGesture(
        DragGesture(minimumDistance: 1)
          .onChanged { g in
            let base = resizeStart ?? box
            if resizeStart == nil { resizeStart = base }
            let dx = g.translation.width / max(1, fitted.width)
            let dy = g.translation.height / max(1, fitted.height)
            var minX = base.minX, maxX = base.maxX, minY = base.minY, maxY = base.maxY
            if dxSign < 0 { minX = min(maxX - 0.06, max(0, base.minX + dx)) }
            else { maxX = max(minX + 0.06, min(1, base.maxX + dx)) }
            if dySign < 0 { minY = min(maxY - 0.06, max(0, base.minY + dy)) }
            else { maxY = max(minY + 0.06, min(1, base.maxY + dy)) }
            box = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
          }
          .onEnded { _ in resizeStart = nil }
      )
  }

  private func fittedVideoRect(in size: CGSize, aspect: CGFloat) -> CGRect {
    guard size.width > 0, size.height > 0, aspect > 0 else { return CGRect(origin: .zero, size: size) }
    let containerAspect = size.width / size.height
    if containerAspect > aspect {
      let h = size.height
      let w = h * aspect
      return CGRect(x: (size.width - w) / 2, y: 0, width: w, height: h)
    } else {
      let w = size.width
      let h = w / aspect
      return CGRect(x: 0, y: (size.height - h) / 2, width: w, height: h)
    }
  }
}
