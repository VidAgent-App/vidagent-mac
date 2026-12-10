// Classic Desktop Multi-Track Timeline Card for the Mac desktop editor:
// - 36pt #262626 Timeline Toolbar with #070709 bottom hairline:
//   Left: + Add, Select/Blade switcher, Undo/Redo, Split, Delete Left/Right, Delete, Freeze, Reverse, Duplicate, Crop
//   Right: Voiceover Mic, Main Track Magnet, Auto Snapping, Preview Axis, Meters, Fit, - Slider +
// - Minimal 112pt Left Track Headers column with monochrome lock/hide/mute icons + #3A3A3A Cover tile
// - Left-anchored multi-track canvas with horizontal scroll, cursor-anchored ⌘+scroll zoom, Blade & Skim hairlines
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import VideoAgentCore

struct MacTimelineActions {
  let undo: () -> Void
  let redo: () -> Void
  let canUndo: Bool
  let canRedo: Bool
  let freeze: () -> Void
  let reverse: () -> Void
  let mirror: () -> Void
  let rotate90: () -> Void
  let crop: () -> Void
  let addMedia: () -> Void
  let addMediaFromFiles: () -> Void
  let openStockLibrary: () -> Void
  let addAudio: () -> Void
  let addText: () -> Void
  let openRecord: () -> Void
  let openCover: () -> Void
  let openGraphs: () -> Void
  let dropAssetAt: (String, Double, MacDropZone) -> Void
  let dropFilesAt: ([URL], Double, MacDropZone) async -> Void
  let muteMarqueeSelection: () -> Void
  let pasteAttributesToSelection: () -> Void
  let duplicateMarqueeSelection: () -> Void
  let deleteMarqueeSelection: () -> Void
}

/// Non-observable interaction bookkeeping for `MacDesktopTimeline` so 120Hz scrollbar drags, trackpad scroll timestamps,
/// and hover-skim throttles never invalidate `MacDesktopTimeline.body`.
@MainActor
/// A Mac zoom as it happens (TimelineEditorModel.desktopLiveZoom): the zoom the lanes are laid out at, the one it's going
/// to, and the point on the timeline's canvas that holds still.
struct DesktopLiveZoom: Equatable {
  var from: Double, to: Double
  var anchorX: CGFloat
  var scale: CGFloat { CGFloat(to / max(from, 1e-6)) }
}

extension TimelineEditorModel {
  /// A step of a zoom: the canvas is stretched to it (MacLiveZoomStretch), and the lanes are laid out at it
  /// once it rests for a moment, or now when it has gone half again in or out (stretched further, its words and handles
  /// would look drawn out).
  func liveDesktopZoom(to next: Double, atX anchorX: CGFloat) {
    let target = TimelineZoom.clamped(next, in: TimelineZoom.desktopRange)
    if let z = desktopLiveZoom, abs(z.anchorX - anchorX) > 0.5 { commitDesktopZoom() }
    let z = DesktopLiveZoom(from: desktopLiveZoom?.from ?? pps, to: target, anchorX: anchorX)
    if desktopLiveZoom != z { desktopLiveZoom = z }
    desktopLiveZoomRest?.cancel()
    if z.scale > 1.5 || z.scale < 1 / 1.5 {
      commitDesktopZoom()
      return
    }
    desktopLiveZoomRest = Task { @MainActor [weak self] in
      try? await Task.sleep(for: .milliseconds(150))
      guard !Task.isCancelled else { return }
      self?.commitDesktopZoom()
    }
  }

  /// Lays the lanes out at a zoom in progress (its end, or a pause), keeping its anchor where it is on the screen.
  func commitDesktopZoom() {
    desktopLiveZoomRest?.cancel()
    desktopLiveZoomRest = nil
    guard let z = desktopLiveZoom else { return }
    desktopLiveZoom = nil
    setDesktopZoomAnchored(to: z.to, atX: z.anchorX)
  }

  /// The zoom set at once, the time under `anchorX` (on the timeline's canvas) staying under it.
  func setDesktopZoomAnchored(to nextPPS: Double, atX anchorX: CGFloat) {
    let clamped = TimelineZoom.clamped(nextPPS, in: TimelineZoom.desktopRange)
    let tAtAnchor = max(0, stripTime(at: anchorX))
    pps = clamped
    let newScroll = Self.desktopLeading + CGFloat(tAtAnchor * clamped) - anchorX
    let maxScroll = MacTimelineHScrollbar.maxScrollX(contentSeconds: desktopContentLength, pps: clamped, viewportWidth: stripWidth)
    desktopScrollX = min(max(0, newScroll), maxScroll)
  }
}

/// The timeline's canvas stretched across to a zoom in progress, around its anchor: the lanes, ruler and playhead move
/// as one picture (a GPU transform, no layout) until the zoom is laid out (TimelineEditorModel.commitDesktopZoom).
private struct MacLiveZoomStretch: ViewModifier {
  let model: TimelineEditorModel
  let width: CGFloat
  func body(content: Content) -> some View {
    let z = model.desktopLiveZoom
    content.scaleEffect(x: z?.scale ?? 1, y: 1, anchor: UnitPoint(x: (z?.anchorX ?? 0) / max(1, width), y: 0))
  }
}

private final class MacTimelineInteractionBox {
  var zoomFrom: Double?
  var marqueeRejected = false
  var marqueeAutoScrollTask: Task<Void, Never>?
  var uiKitHoverInside = false
  var scrollbarDragging = false
  var lastScrollActivity: CFTimeInterval = 0
  var lastSkimSeekAt: CFTimeInterval = 0
  var skimThrottleTask: Task<Void, Never>?
  /// Non-observed viewport dimensions so `.onChange(of: w/h)` inside GeometryReader never forces a 2nd body pass.
  var viewportWidth: CGFloat = 800
  var viewportHeight: CGFloat = 240
  var lastStripLeft: CGFloat = 0
  /// Cached snap targets built once on playhead drag start rather than on every 120Hz drag event.
  var dragSnapTargets: [Double]? = nil
}

struct MacDesktopTimeline<StripContent: View>: View {
  let model: TimelineEditorModel
  @Bindable var desktop: MacEditorState
  let actions: MacTimelineActions
  @ViewBuilder let stripContent: (CGFloat, CGFloat) -> StripContent

  @State private var stringDropTargeted = false
  @State private var urlDropTargeted = false
  @State private var marqueeStartContentX: CGFloat?
  @State private var marqueeStartY: CGFloat?
  @State private var marqueeCurrentViewport: CGPoint?
  @GestureState private var marqueeDragActive = false
  @GestureState private var marqueePillDragging = false
  @State private var interaction = MacTimelineInteractionBox()

  private var viewportWidth: CGFloat { interaction.viewportWidth }
  private var viewportHeight: CGFloat { interaction.viewportHeight }

  private var dropTargeted: Bool { stringDropTargeted || urlDropTargeted }
  private var hasDesktopModalOverlay: Bool {
    desktop.showShortcuts || desktop.showExportDialog || desktop.showProjectSettings
      || desktop.showPasteAttributes || desktop.autoDuckSheetTrack != nil
  }

  static var headerWidth: CGFloat { 164 }
  static var rulerHeight: CGFloat { TimelineEditorModel.rulerHeight }
  static var toolbarHeight: CGFloat { 36 }

  var body: some View {
    VStack(spacing: 0) {
      // (worked out in a view of its own: what its buttons read, what's selected, the In and Out, the marker under the
      // playhead, mustn't work the whole timeline out again)
      DeferredPane { toolbar }
      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      if let activeID = model.activeCompoundID,
         let activeComp = model.compounds.first(where: { $0.id == activeID }) {
        let m = model.cut.resolveCompound(activeComp)
        MacCompoundBreadcrumbBar(
          compoundName: activeComp.name,
          layerCount: m.layerCount,
          onBack: { model.exitCompoundClip() },
          onUngroup: { model.ungroupCompoundClip(activeID) }
        )
        .background {
          // Only bind Escape when Select tool is active and no text field or sheet/modal owns focus
          if desktop.tool == .select && !TimelineMenu.shared.typing && !TimelineMenu.shared.covered
            && !desktop.showShortcuts && !desktop.showExportDialog && !desktop.showPasteAttributes
            && desktop.autoDuckSheetTrack == nil && desktop.renamingCompoundID == nil {
            Button("") {
              guard !TypingKeys.typing && !TimelineMenu.shared.covered else { return }
              model.exitCompoundClip()
            }
              .keyboardShortcut(.escape, modifiers: [])
              .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
          }
        }
      }

      HStack(spacing: 0) {
        // Left fixed Track Headers column
        MacTrackHeadersColumn(model: model, desktop: desktop, actions: actions)
          .frame(width: Self.headerWidth)
        Rectangle().fill(MacTheme.hairline).frame(width: 1)

        // Center Classic Left-Anchored Multi-Track Canvas
        GeometryReader { geo in
          let w = max(1, geo.size.width), h = max(1, geo.size.height)
          let dl = DesktopTrackLayout(model: model, viewportHeight: h)
          ZStack(alignment: .topLeading) {
            MacTheme.panelBg

            // Subtle Main Track band + top/bottom horizontal rails anchoring upper layers above & audio below
            ZStack(alignment: .topLeading) {
              Rectangle()
                .fill(MacTheme.textPrimary.opacity(0.025))
                .frame(width: w, height: dl.mainBandHeight)
              Rectangle()
                .fill(MacTheme.hairline)
                .frame(width: w, height: 1)
              Rectangle()
                .fill(MacTheme.hairline)
                .frame(width: w, height: 1)
                .offset(y: dl.mainBandHeight - 1)
              if model.laneShape.noPieces && model.laneShape.tracks == 0 && model.laneShape.clipOverlays == 0 {
                HStack(spacing: 6) {
                  Image(systemName: "film.stack")
                    .font(.system(size: 11.5, weight: .medium))
                  Text("Drag material here and start to create")
                    .font(.system(size: 11.5, weight: .regular))
                }
                .foregroundStyle(MacTheme.textSecondary)
                .frame(width: w, height: dl.mainBandHeight)
              }
            }
            .offset(y: dl.mainBandTop)
            .allowsHitTesting(false)

            // Track lanes (shifted by leadingInset - desktopScrollX)
            stripContent(w, h)
              .allowsHitTesting(desktop.tool == .select)

            // 45° diagonal hatch overlays across every locked track lane (clipped strictly below ruler)
            MacLockedTrackHatchOverlay(model: model, layout: dl, width: w, height: h)
              .allowsHitTesting(false)
              .zIndex(6)

            // Collapsed Compound Clip blocks on Main Timeline (isolated scroll reader so MacDesktopTimeline.body stays static on scroll)
            if model.activeCompoundID == nil && !model.displayedCompounds.isEmpty {
              MacDesktopCompoundBlocksOverlay(model: model, layout: dl, width: w, height: h)
                .allowsHitTesting(desktop.tool == .select)
                .zIndex(7)
            }

            if dl.inlineKeyframeH > 0 {
              MacInlineKeyframeLane(model: model, width: w, height: dl.inlineKeyframeH)
                .allowsHitTesting(desktop.tool == .select)
                .offset(y: dl.inlineKeyframeY)
                .zIndex(8)
            }

            // Active snap guide line (isolated scroll/snap reader so MacDesktopTimeline.body doesn't subscribe to snapLine or desktopScrollX)
            MacDesktopSnapLineOverlay(model: model, width: w, height: h)
              .zIndex(13)

            // Pinned clickable/draggable Time Ruler across the top (with interactive timeline markers)
            MacDesktopRuler(model: model, desktop: desktop, width: w, height: Self.rulerHeight)
              .zIndex(10)

            // Blade / Hover-Skimming vertical hairline & badge (isolated child view so hover does not invalidate MacDesktopTimeline.body)
            MacTimelineHoverOverlay(model: model, desktop: desktop, height: h)
              .zIndex(14)

            PlayheadReader(model: model) { time in
              let shownTime = desktop.skimReturnTime ?? time
              let px = model.stripX(at: shownTime)
              let frameW = CGFloat(1.0 / Double(max(1, model.cut.fps)) * model.pps)
              let snappedToHead = model.snapLine.map { abs($0 - shownTime) <= 0.015 } ?? false
              if px >= -20 && px <= w + 20 {
                MacDesktopPlayhead(
                  height: h,
                  frameWidth: frameW >= 3 ? frameW : 0,
                  snapped: snappedToHead,
                  onDragStart: {
                    desktop.previewingSourceClip = nil
                    if let back = desktop.skimReturnTime {
                      desktop.skimReturnTime = nil
                      desktop.skimTime = nil
                      model.scrub(to: min(model.cut.videoLength, max(0, back)))
                    } else {
                      desktop.skimTime = nil
                    }
                    model.pause()
                    if model.snappingEnabled {
                      let rangeMarks = [desktop.inPoint, desktop.outPoint].compactMap { $0 }
                      var targets = model.cut.starts + [model.cut.duration] + desktop.markers.map(\.time) + rangeMarks
                      targets += model.clipMarkerSnapTimes(in: model.cut)
                      interaction.dragSnapTargets = targets
                    } else {
                      interaction.dragSnapTargets = nil
                    }
                  },
                  onDragToX: { locX in
                    let clampedX = max(0, min(w, locX))
                    let rawT = max(0, min(model.cut.videoLength, model.stripTime(at: clampedX)))
                    let t: Double
                    if model.snappingEnabled, let targets = interaction.dragSnapTargets {
                      let threshold = 8.0 / max(1.0, model.pps)
                      if let hit = targets.min(by: { abs($0 - rawT) < abs($1 - rawT) }), abs(hit - rawT) <= threshold {
                        t = max(0, min(model.cut.videoLength, hit))
                      } else {
                        t = rawT
                      }
                    } else {
                      t = rawT
                    }
                    model.scrub(to: t, fast: true)
                  },
                  onDragEnd: {
                    interaction.dragSnapTargets = nil
                    model.scrub(to: model.time, fast: false)
                  }
                )
                .offset(x: px - 7, y: 0)
              }
            }
            .zIndex(15)

            // Select Leftward ([) / Select Rightward (]) click overlay
            if desktop.tool == .selectLeftward || desktop.tool == .selectRightward {
              let isLeft = desktop.tool == .selectLeftward
              Color.clear
                .frame(width: w, height: max(0, h - Self.rulerHeight))
                .contentShape(Rectangle())
                .macCursor(.pointingHand, active: true)
                .onTapGesture { loc in
                  let clickT = max(0, model.stripTime(at: loc.x))
                  selectDirectionally(at: clickT, leftward: isLeft)
                  desktop.tool = .select
                  MacCursor.set(.arrow)
                }
                .offset(y: Self.rulerHeight)
                .background {
                  if !hasDesktopModalOverlay {
                    Button("") {
                      guard !TypingKeys.typing, !hasDesktopModalOverlay else { return }
                      desktop.tool = .select; MacCursor.set(.arrow); model.show("Select mode", for: 1)
                    }
                    .keyboardShortcut(.escape, modifiers: [])
                    .opacity(0).frame(width: 0, height: 0)
                  }
                }
                .zIndex(16)
            }

            // Blade click overlay (strictly below rulerHeight so ruler & playhead stay clickable and Y matches strip exactly)
            if desktop.tool == .blade {
              Color.clear
                .frame(width: w, height: max(0, h - Self.rulerHeight))
                .contentShape(Rectangle())
                .macCursor(.crosshair, active: desktop.tool == .blade)
                .onTapGesture { loc in
                  let parked = desktop.skimReturnTime ?? model.time
                  desktop.previewingSourceClip = nil
                  desktop.skimReturnTime = nil
                  desktop.skimTime = nil
                  let rawT = max(0, min(model.cut.videoLength, model.stripTime(at: loc.x)))
                  let cutT = model.bladeSnappedTime(rawT, parkedPlayhead: parked).time
                  model.splitAt(cutT, y: loc.y + Self.rulerHeight)
                }
                .offset(y: Self.rulerHeight)
                .background {
                  if !hasDesktopModalOverlay {
                    Button("") {
                      guard !TypingKeys.typing, !hasDesktopModalOverlay else { return }
                      desktop.tool = .select; MacCursor.set(.arrow); model.show("Select tool", for: 1)
                    }
                    .keyboardShortcut(.escape, modifiers: [])
                    .opacity(0).frame(width: 0, height: 0)
                  }
                }
                .zIndex(16)
            }

            // Isolated playhead auto-follow observer (avoids reading model.time in MacDesktopTimeline.body at 60Hz)
            PlayheadReader(model: model) { t in
              Color.clear
                .frame(width: 0, height: 0)
                .onChange(of: t) { _, nt in
                  guard model.playing else { return }
                  let px = model.stripX(at: nt)
                  if px > w - 48 {
                    let target = max(0, CGFloat(nt * model.pps) - w * 0.25)
                    model.desktopScrollX = min(maxScrollX(viewportWidth: w), target)
                  } else if px < 16 {
                    model.desktopScrollX = max(0, CGFloat(nt * model.pps) - 32)
                  }
                }
            }
            .allowsHitTesting(false)

            // Marquee multi-select rectangle (cyan translucent box while dragging empty timeline space)
            if let rect = marqueeRect {
              Rectangle()
                .fill(MacTheme.accent.opacity(0.14))
                .overlay(Rectangle().strokeBorder(MacTheme.accent, lineWidth: 1.25))
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .allowsHitTesting(false)
                .zIndex(19)
            }

            // Subtle drop target highlight on Main Track (no noisy multi-lane text banners)
            if dropTargeted {
              let mainTop = max(Self.rulerHeight + 1, dl.mainBandTop)
              let mainBottom = min(h - 2, dl.clipsBottom)
              let mainH = mainBottom - mainTop
              if dl.clipsBottom > Self.rulerHeight + 12 && mainH >= 20 {
                RoundedRectangle(cornerRadius: 5)
                  .fill(MacTheme.accent.opacity(0.06))
                  .overlay(
                    RoundedRectangle(cornerRadius: 5)
                      .strokeBorder(MacTheme.accent.opacity(0.85), lineWidth: 1.5)
                  )
                  .frame(width: max(0, w - 8), height: mainH)
                  .offset(x: 4, y: mainTop)
                  .allowsHitTesting(false)
                  .zIndex(20)
              }
            }

            // Live mouse click-drag ghost (isolated reader so 120Hz pointer updates don't re-evaluate MacDesktopTimeline.body)
            MacDesktopClipDragGhostHost(model: model, viewportWidth: w, viewportHeight: h)
              .zIndex(21)
          }
          // (a zoom in progress stretches all of it as one picture: MacLiveZoomStretch)
          .modifier(MacLiveZoomStretch(model: model, width: w))
          .background(MacTheme.panelBg)
          .frame(width: w, height: h, alignment: .topLeading)
          .clipped()
          .coordinateSpace(.named("strip"))
          // Bottom horizontal scrollbar (isolated scroll reader so dragging it never invalidates MacDesktopTimeline.body!)
          .overlay(alignment: .bottom) {
            MacTimelineHScrollbarHost(
              model: model,
              viewportWidth: w,
              onDragStateChange: { dragging in
                interaction.scrollbarDragging = dragging
              },
              onScrollActivity: {
                interaction.lastScrollActivity = CACurrentMediaTime()
                if desktop.hoverX != nil || desktop.skimReturnTime != nil {
                  handleTimelineHoverExit()
                }
              }
            )
          }
          // Right-edge vertical scrollbar, shown while the lanes are taller than the timeline
          .overlay(alignment: .topTrailing) {
            MacTimelineVScrollbarHost(model: model, viewportHeight: h) {
              interaction.lastScrollActivity = CACurrentMediaTime()
            }
            .padding(.top, Self.rulerHeight + 2)
            .padding(.bottom, 18)
            .padding(.trailing, 1)
          }
          // Floating selection bars sit top-docked right beneath the ruler so A1/A2 audio lanes
          // and the bottom horizontal scrollbar stay completely unobstructed.
          .overlay(alignment: .top) {
            VStack(spacing: 6) {
              if desktop.marqueeTotalCount > 0 {
                marqueeActionBar(viewportWidth: w)
              }
            }
            .padding(.top, Self.rulerHeight + 6)
            .padding(.horizontal, 8)
          }
          .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            // (the pointer leaves for another app without an exit: the blade's line and preview axis don't stay behind)
            handleTimelineHoverExit()
          }
          // Top-level non-blocking hover tracker so Preview Axis skims the center Player across all clips & lanes
          .overlay {
            MacTimelineSuperviewHoverCatcher(
              suppressed: hasDesktopModalOverlay,
              onMove: { pt in
                interaction.uiKitHoverInside = true
                handleTimelineHoverMove(pt, width: w)
              },
              onExit: {
                interaction.uiKitHoverInside = false
                handleTimelineHoverExit()
              }
            )
            .frame(width: w, height: h)
            .allowsHitTesting(false)
          }
          // Marquee box multi-select on empty timeline space with horizontal edge auto-scrolling
          .simultaneousGesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .named("strip"))
              .updating($marqueeDragActive) { _, state, _ in state = true }
              .onChanged { g in
                guard desktop.tool == .select && model.desktopClipDrag == nil && !interaction.scrollbarDragging else {
                  if marqueeStartContentX != nil { stopMarqueeSelectionDrag() }
                  return
                }
                if marqueeStartContentX == nil && !interaction.marqueeRejected {
                  let hasScrollbar = MacTimelineHScrollbar.maxScrollX(
                    contentSeconds: model.desktopContentLength,
                    pps: model.pps,
                    viewportWidth: w
                  ) > 0.5
                  let bottomExclusion: CGFloat = hasScrollbar ? 20 : 0
                  if g.startLocation.y < Self.rulerHeight || g.startLocation.y >= h - bottomExclusion || pointHitsBlock(g.startLocation) {
                    interaction.marqueeRejected = true
                    return
                  }
                  beginMarquee(at: g.startLocation)
                }
                guard !interaction.marqueeRejected else { return }
                marqueeCurrentViewport = CGPoint(x: g.location.x, y: max(Self.rulerHeight, min(h, g.location.y)))
                refreshMarqueeSelection()
              }
              .onEnded { g in
                stopMarqueeSelectionDrag()
              }
          )
          .onChange(of: marqueeDragActive) { _, active in
            if !active { stopMarqueeSelectionDrag() }
          }
          // Desktop scroll/zoom catcher: horizontal scroll pans timeline, vertical scrolls lanes, ⌘+scroll zooms at cursor
          .background {
            MacTimelineScrollCatcher(
              onHorizontalScroll: { dx in
                interaction.lastScrollActivity = CACurrentMediaTime()
                if desktop.hoverX != nil || desktop.skimReturnTime != nil { handleTimelineHoverExit() }
                scrollTimeline(by: -dx, viewportWidth: w)
              },
              onVerticalScroll: { dy in
                interaction.lastScrollActivity = CACurrentMediaTime()
                if !MacTimelineLanes.scrollLanes(model: model, by: dy, viewportHeight: h) {
                  if desktop.hoverX != nil || desktop.skimReturnTime != nil { handleTimelineHoverExit() }
                  scrollTimeline(by: -dy, viewportWidth: w)
                }
              },
              onZoom: { delta, cursorX in
                interaction.lastScrollActivity = CACurrentMediaTime()
                if desktop.hoverX != nil || desktop.skimReturnTime != nil { handleTimelineHoverExit() }
                zoomAnchored(by: delta, atX: cursorX, viewportWidth: w)
              }
            )
          }
          // Native SwiftUI continuous hover fallback across the entire timeline canvas
          .onContinuousHover(coordinateSpace: .local) { phase in
            switch phase {
            case .active(let pt):
              guard !hasDesktopModalOverlay else {
                handleTimelineHoverExit()
                return
              }
              handleTimelineHoverMove(pt, width: w)
            case .ended:
              if !interaction.uiKitHoverInside {
                handleTimelineHoverExit()
              }
            }
          }
          .simultaneousGesture(
            MagnifyGesture()
              .onChanged { g in
                let from = interaction.zoomFrom ?? model.desktopLiveZoom?.to ?? model.pps
                if interaction.zoomFrom == nil { interaction.zoomFrom = from }
                let next = TimelineZoom.pinched(from: from, magnification: g.magnification, range: TimelineZoom.desktopRange)
                let anchorX = max(0, min(w, g.startLocation.x))
                model.liveDesktopZoom(to: next, atX: anchorX)
              }
              .onEnded { _ in
                interaction.zoomFrom = nil
                model.commitDesktopZoom()
              }
          )
          .onAppear {
            _ = MacLiveResize.shared
            interaction.viewportWidth = w
            interaction.viewportHeight = h
            interaction.lastStripLeft = geo.frame(in: .global).minX
            model.desktopTimelineHeight = h
            model.stripWidth = w
            model.stripLeft = interaction.lastStripLeft
            model.updateStripPage()
          }
          .onChange(of: w) { _, nw in
            interaction.viewportWidth = nw
            if MacLiveResize.shared.isResizing {
              // Expand stripWidth monotonically while widening so right-side culled blocks never appear blank;
              // defer shrink/clamp until live resize settles.
              if nw > model.stripWidth + 64 {
                model.stripWidth = nw
              }
              return
            }
            model.stripWidth = nw
            clampScroll(viewportWidth: nw)
          }
          .onChange(of: h) { _, nh in
            interaction.viewportHeight = nh
            guard !MacLiveResize.shared.isResizing else { return }
            model.desktopTimelineHeight = nh
          }
          .onChange(of: dl.overflow) { _, over in if model.laneScroll > over { model.laneScroll = over } }
          .onChange(of: geo.frame(in: .global).minX) { _, lx in
            interaction.lastStripLeft = lx
            guard !MacLiveResize.shared.isResizing else { return }
            model.stripLeft = lx
          }
          .onReceive(NotificationCenter.default.publisher(for: .macLiveResizeDidEnd)) { _ in
            if abs(model.stripWidth - interaction.viewportWidth) > 0.5 {
              model.stripWidth = interaction.viewportWidth
              clampScroll(viewportWidth: interaction.viewportWidth)
            }
            if abs(model.desktopTimelineHeight - interaction.viewportHeight) > 0.5 {
              model.desktopTimelineHeight = interaction.viewportHeight
            }
            if abs(model.stripLeft - interaction.lastStripLeft) > 0.5 {
              model.stripLeft = interaction.lastStripLeft
            }
          }
          .onChange(of: model.playing) { _, isPlaying in
            if isPlaying {
              desktop.previewingSourceClip = nil
              desktop.skimReturnTime = nil
              desktop.skimTime = nil
            }
          }
          .onChange(of: desktop.tool) { _, tool in
            if tool != .select { stopMarqueeSelectionDrag() }
            if tool == .select && !desktop.skimEnabled, let back = desktop.skimReturnTime {
              desktop.skimReturnTime = nil
              desktop.skimTime = nil
              if !model.playing { model.scrub(to: min(model.cut.videoLength, max(0, back))) }
            }
          }
          .onChange(of: desktop.skimEnabled) { _, on in
            if !on && desktop.tool == .select, let back = desktop.skimReturnTime {
              desktop.skimReturnTime = nil
              desktop.skimTime = nil
              if !model.playing { model.scrub(to: min(model.cut.videoLength, max(0, back))) }
            }
          }
          .onDisappear {
            stopMarqueeSelectionDrag()
            if model.desktopClipDrag != nil {
              model.desktopClipDrag = nil
              MacCursor.set(.arrow)
            }
          }
          // Accept drag-and-drop at cursor from Left Browser ("va-clip:", "va-effect:", "va-filter:", "va-adjust:", "va-transition:", "va-text:")
          .dropDestination(for: String.self) { items, loc in
            let dropT = max(0, model.stripTime(at: loc.x))
            let layout = DesktopTrackLayout(model: model, viewportHeight: viewportHeight)
            let ovRows = model.cut.clipOverlayRows
            let zone = layout.resolveDropZone(
              at: loc,
              hasPieces: !model.cut.pieces.isEmpty,
              pieceIndexAtTime: { model.cut.index(at: dropT) },
              overlayHit: { row in
                model.cut.clipOverlays.indices.last { j in
                  let x0 = model.stripX(at: model.cut.clipOverlays[j].from)
                  let bw = max(24, CGFloat(model.cut.clipOverlays[j].length * model.pps))
                  return loc.x >= x0 - 2 && loc.x <= x0 + bw + 2 && min(ovRows[j], TimelineStrip.clipOverlayRowsShown - 1) == row
                }
              }
            )
            var handled = false
            for s in items where s.hasPrefix("va-") {
              actions.dropAssetAt(s, dropT, zone)
              handled = true
            }
            return handled
          } isTargeted: { stringDropTargeted = $0 }
          // Native UIKit Finder file & folder drop catcher onto timeline
          .background {
            MacFinderFileDropCatcher(
              onTargeted: { targeted, _ in urlDropTargeted = targeted },
              onDrop: { files, loc in
                let dropT = max(0, model.stripTime(at: loc.x))
                let layout = DesktopTrackLayout(model: model, viewportHeight: viewportHeight)
                let zone: MacDropZone
                if model.cut.pieces.isEmpty || loc.y < Self.rulerHeight {
                  zone = .mainTrack(pieceIndex: nil)
                } else if loc.y < max(Self.rulerHeight, layout.mainBandTop) {
                  zone = .upperTrack(row: layout.overlayDropRow(atY: loc.y))
                } else if loc.y > layout.clipsBottom {
                  zone = .lowerTrack
                } else {
                  zone = .mainTrack(pieceIndex: model.cut.index(at: dropT))
                }
                await actions.dropFilesAt(files, dropT, zone)
              }
            )
          }
          // The empty timeline's menu: the right-click menu
          .contextMenu {
            Button("Select All") { selectAllFromMenu() }
            Button("Select to End") { selectDirectionally(at: model.time, leftward: false) }
            Button("Select to Start") { selectDirectionally(at: model.time, leftward: true) }
            Divider()
            Button("Paste") { model.paste() }
            Button("Zoom to Fit") { fitTimeline(viewportWidth: w) }
            if model.laneShape.hasGaps && !model.isRowLocked(.main, row: 0) {
              Divider()
              Button("Close All Gaps") { model.closeAllGaps() }
            }
            Divider()
            Button("Add Media…", action: actions.addMedia)
            Button("Choose from Photos & Stock Library…", action: actions.openStockLibrary)
            Button("Add Text", action: actions.addText)
          }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Timeline")

        // Right collapsible Live Stereo VU Audio Level Meter
        if desktop.showMeters {
          Rectangle().fill(MacTheme.hairline).frame(width: 1)
          MacAudioMeterColumn(model: model)
            .frame(width: 44)
        }
      }
    }
    .background(MacTheme.panelBg)
  }

  // MARK: - Floating multi-select action bar

  /// Action bar for marquee / multi-clip selection. Wraps in horizontal scrolling if needed so it never clips off
  /// narrow windows.
  private func marqueeActionBar(viewportWidth: CGFloat) -> some View {
    let fontSize: CGFloat = 11
    let row = HStack(spacing: 8) {
      Text("\(desktop.marqueeTotalCount) selected")
        .font(.system(size: fontSize, weight: .semibold).monospacedDigit())
        .foregroundStyle(MacTheme.textPrimary)
        .accessibilityIdentifier("mac.marquee.count")
      Rectangle().fill(MacTheme.subtleLine).frame(width: 1, height: 12)
      if desktop.marqueeHasMovableLayers {
        Label("Drag to Move", systemImage: "arrow.left.and.right")
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(MacTheme.textSecondary)
          .padding(.horizontal, 6).padding(.vertical, 2)
          .background(MacTheme.controlBg, in: Capsule())
          .macCursor(.openHand, active: true)
          .gesture(
            DragGesture(minimumDistance: 3, coordinateSpace: .named("strip"))
              .updating($marqueePillDragging) { _, state, _ in state = true }
              .onChanged { g in
                model.dragMarqueeSelection(by: Double(g.translation.width) / max(1, model.pps))
              }
              .onEnded { _ in
                model.endMarqueeSelectionDrag()
              }
          )
          .onChange(of: marqueePillDragging) { was, now in
            if was && !now { model.endMarqueeSelectionDrag() }
          }
          .onDisappear { if marqueePillDragging { model.endMarqueeSelectionDrag() } }
      }
      if model.canPasteAttributes {
        Button(action: actions.pasteAttributesToSelection) {
          Label("Paste Attrs", systemImage: "paintbrush.pointed")
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(MacTheme.accentText)
        }
        .buttonStyle(.plain)
      }
      if !desktop.marqueePieces.isEmpty || !desktop.marqueeTracks.isEmpty || !desktop.marqueeClipOverlays.isEmpty {
        Button(action: actions.muteMarqueeSelection) {
          Label("Mute", systemImage: "speaker.slash")
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(MacTheme.textSecondary)
        }
        .buttonStyle(.plain)
        Button {
          model.toggleDeactivateActiveSelection()
        } label: {
          Label("Deactivate", systemImage: "eye.slash")
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(MacTheme.textSecondary)
        }
        .buttonStyle(.plain)
        .help("Deactivate / Activate Clip (V)")
      }
      if model.canSyncVideoToSound() {
        Button {
          Task { await model.syncVideoToSound() }
        } label: {
          Label("Sync Audio", systemImage: "waveform.and.magnifyingglass")
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(MacTheme.accentText)
        }
        .buttonStyle(.plain)
        .help("Sync video to sound using waveform alignment")
      }
      if desktop.marqueeTotalCount >= 2 {
        Button {
          model.groupActiveSelection()
        } label: {
          Label("Group", systemImage: "point.3.connected.trianglepath.dotted")
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(MacTheme.textPrimary)
        }
        .buttonStyle(.plain)
        .help("Group Selected Clips (⌘G)")
      }
      Button {
        if model.createCompoundFromActiveSelection() {
          desktop.clearMarquee()
        }
      } label: {
        Label("Compound", systemImage: "square.stack.3d.up.fill")
          .font(.system(size: fontSize, weight: .medium))
          .foregroundStyle(Color(red: 0.68, green: 0.60, blue: 1.0))
      }
      .buttonStyle(.plain)
      .help("Create Compound Clip (⌥G)")
      Button(action: actions.duplicateMarqueeSelection) {
        Label("Duplicate", systemImage: "plus.square.on.square")
          .font(.system(size: fontSize, weight: .medium))
          .foregroundStyle(MacTheme.accentText)
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("mac.marquee.duplicate")
      Button {
        actions.deleteMarqueeSelection()
      } label: {
        Label("Delete", systemImage: "trash")
          .font(.system(size: fontSize, weight: .semibold))
          .foregroundStyle(Color(red: 0.96, green: 0.36, blue: 0.36))
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("mac.marquee.delete")
      Button {
        desktop.clearMarquee()
        model.clearDesktopMarquee()
      } label: {
        Image(systemName: "xmark")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(MacTheme.textMuted)
          .frame(width: 18, height: 18)
      }
      .buttonStyle(.plain)
      .help("Clear Selection")
      .accessibilityLabel("Clear Selection")
      .accessibilityIdentifier("mac.marquee.clear")
    }
    .fixedSize(horizontal: true, vertical: false)

    return ViewThatFits(in: .horizontal) {
      row
      ScrollView(.horizontal, showsIndicators: false) { row }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 5)
    .frame(maxWidth: max(120, viewportWidth - 16))
    .background(MacTheme.headerBg.opacity(0.96), in: Capsule())
    .overlay(Capsule().strokeBorder(MacTheme.accent.opacity(0.5), lineWidth: 1))
    .shadow(color: .black.opacity(0.45), radius: 8, y: 2)
  }


  /// Wraps `toolbarRow` in `ViewThatFits` so narrow windows (<940pt) scroll cleanly instead of clipping the Zoom slider.
  private var toolbar: some View {
    ViewThatFits(in: .horizontal) {
      toolbarRow
      ScrollView(.horizontal, showsIndicators: false) { toolbarRow }
    }
    .frame(height: Self.toolbarHeight)
    .background(MacTheme.panelBg)
  }

  private var toolbarRow: some View {
    HStack(spacing: 4) {
      toolbarIcon("plus", help: "Add Media…", disabled: false, id: "timeline.addMedia", action: actions.addMedia)
        .contextMenu {
          Button("Import Files from Mac…", action: actions.addMedia)
          Button("Choose from Photos & Stock Library…", action: actions.openStockLibrary)
        }

      // Tool mode switcher: Select (A) | Split (B) + dropdown menu (Select A, Split B, Select Leftward [, Select Rightward ])
      HStack(spacing: 1) {
        toolModePill(.select, icon: "cursorarrow", title: "Select Mode (A)")
        toolModePill(.blade, icon: "scissors", title: "Split Mode (B)")
        Menu {
          ForEach(MacTimelineTool.allCases, id: \.self) { t in
            Button {
              desktop.tool = t
              if t == .select { MacCursor.set(.arrow) }
              model.show("\(t.title) (\(t.shortKey))", for: 1.1)
            } label: {
              HStack {
                Label("\(t.title)  (\(t.shortKey))", systemImage: t.icon)
                if desktop.tool == t { Image(systemName: "checkmark") }
              }
            }
          }
        } label: {
          HStack(spacing: 2) {
            if desktop.tool == .selectLeftward || desktop.tool == .selectRightward {
              Image(systemName: desktop.tool.icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(MacTheme.accentText)
            }
            Image(systemName: "chevron.down")
              .font(.system(size: 7.5, weight: .bold))
              .foregroundStyle(desktop.tool == .selectLeftward || desktop.tool == .selectRightward ? MacTheme.accentText : MacTheme.textMuted)
          }
          .frame(width: desktop.tool == .selectLeftward || desktop.tool == .selectRightward ? 28 : 16, height: 20)
          .background(desktop.tool == .selectLeftward || desktop.tool == .selectRightward ? MacTheme.panelBg : Color.clear, in: RoundedRectangle(cornerRadius: 4))
          .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .help("Selection & Split Tools (A, B, [, ])")
      }
      .padding(2)
      .background(MacTheme.toggleWell, in: RoundedRectangle(cornerRadius: 5))

      toolbarDivider

      // Undo / Redo
      toolbarIcon("arrow.uturn.backward", help: "Undo (⌘Z)", disabled: !actions.canUndo, id: "timeline.undo", action: actions.undo)
      toolbarIcon("arrow.uturn.forward", help: "Redo (⇧⌘Z)", disabled: !actions.canRedo, id: "timeline.redo", action: actions.redo)

      // Split, Split All, Delete Left, Delete Right, Trash, and Three-Point In/Out Range
      toolbarIcon("square.split.2x1", help: "Split at Playhead (⌘B)", disabled: model.laneShape.noPieces && !hasSelection, id: "mac.timeline.split") { model.splitActiveOrMain() }
      toolbarIcon("square.split.2x2", help: "Split All Tracks (⇧⌘B)", disabled: model.laneShape.noPieces) { model.splitAllAtPlayhead() }
      toolbarIcon("arrow.left.to.line.compact", help: "Delete Left (Q)", disabled: model.laneShape.noPieces && !hasSelection) { model.deleteSide(before: true) }
      toolbarIcon("arrow.right.to.line.compact", help: "Delete Right (W)", disabled: model.laneShape.noPieces && !hasSelection) { model.deleteSide(before: false) }
      toolbarIcon("trash", help: "Delete (⌫)", disabled: !hasSelection && !desktop.hasInOut, id: "mac.timeline.delete") {
        if !hasSelection, let r = desktop.effectiveRange(duration: model.cut.duration) {
          if model.executeRangeDelete(from: r.lo, to: r.hi, forceRipple: desktop.mainTrackMagnet) {
            desktop.clearInOut()
          }
        } else {
          model.deleteActiveSelection()
        }
      }

      toolbarDivider

      // Mark In [ (I), Mark Out ] (O), and active Range quick actions
      Button {
        desktop.previewingSourceClip = nil
        desktop.skimReturnTime = nil
        desktop.skimTime = nil
        desktop.markIn(at: model.time, maxDuration: max(model.cut.duration, model.cut.videoLength))
        model.show("In \(TimelineEditor.clock(desktop.inPoint ?? model.time))", for: 1.1)
      } label: {
        RangeBracketIcon(isIn: true)
          .stroke(desktop.inPoint != nil ? MacTheme.accentText : MacTheme.textSecondary,
                  style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
          .frame(width: 9, height: 12)
          .frame(width: 24, height: 24)
          .background(desktop.inPoint != nil ? MacTheme.toggleWell : Color.clear, in: RoundedRectangle(cornerRadius: 5))
      }
      .buttonStyle(.plain)
      .disabled(model.laneShape.noPieces)
      .help("Mark In (I)")
      .accessibilityLabel("Mark In")
      .accessibilityIdentifier("mac.markIn")

      Button {
        desktop.previewingSourceClip = nil
        desktop.skimReturnTime = nil
        desktop.skimTime = nil
        desktop.markOut(at: model.time, maxDuration: max(model.cut.duration, model.cut.videoLength))
        model.show("Out \(TimelineEditor.clock(desktop.outPoint ?? model.time))", for: 1.1)
      } label: {
        RangeBracketIcon(isIn: false)
          .stroke(desktop.outPoint != nil ? MacTheme.accentText : MacTheme.textSecondary,
                  style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
          .frame(width: 9, height: 12)
          .frame(width: 24, height: 24)
          .background(desktop.outPoint != nil ? MacTheme.toggleWell : Color.clear, in: RoundedRectangle(cornerRadius: 5))
      }
      .buttonStyle(.plain)
      .disabled(model.laneShape.noPieces)
      .help("Mark Out (O)")
      .accessibilityLabel("Mark Out")
      .accessibilityIdentifier("mac.markOut")

      // (the edit's length read only while there's an In or Out: read always, a trim worked out the whole frame each step)
      if desktop.hasInOut, let r = desktop.effectiveRange(duration: max(model.cut.duration, model.cut.videoLength)) {
        HStack(spacing: 4) {
          Button {
            if model.playing { model.pause() } else { model.playRange(from: r.lo, to: r.hi) }
          } label: {
            Image(systemName: "play.fill")
              .font(.system(size: 9, weight: .bold))
              .foregroundStyle(MacTheme.accentText)
              .frame(width: 18, height: 18)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .help("Play In to Out (/)")

          Button {
            if let cutRange = desktop.effectiveRange(duration: model.cut.duration),
               model.executeRangeDelete(from: cutRange.lo, to: cutRange.hi, forceRipple: true) {
              desktop.clearInOut()
            }
          } label: {
            Text("Ripple")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(MacTheme.accentText)
              .padding(.horizontal, 4)
              .frame(height: 18)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .help("Ripple Delete Range (⇧⌫)")
          .accessibilityIdentifier("mac.rippleDeleteRange")

          Button {
            desktop.clearInOut()
            model.show("Cleared In and Out", for: 1.0)
          } label: {
            Image(systemName: "xmark")
              .font(.system(size: 8.5, weight: .bold))
              .foregroundStyle(MacTheme.textMuted)
              .frame(width: 16, height: 18)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .help("Clear In and Out (⌥X)")
        }
        .padding(.horizontal, 4)
        .frame(height: 22)
        .background(MacTheme.toggleWell, in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(MacTheme.accent.opacity(0.35), lineWidth: 1))
      }

      toolbarDivider

      // Clip transforms: Freeze, Reverse, Mirror & Rotate tucked in one menu (rarely needed, kept off the bar), then
      // Duplicate, Crop, Marker, Keyframe Curves
      let hasVisualSelection = model.selected != nil || model.selectedClipOverlay != nil
      Menu {
        // (a view of its own: whether it can freeze reads the playhead, which mustn't work the timeline's frame out again)
        MacFreezeMenuItem(model: model, freeze: actions.freeze)
        Button {
          actions.reverse()
        } label: {
          Label("Reverse", systemImage: "arrow.uturn.left")
        }
        .disabled(!hasVisualSelection)
        Button {
          actions.mirror()
        } label: {
          Label("Mirror", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
        }
        .disabled(!hasVisualSelection)
        Button {
          actions.rotate90()
        } label: {
          Label("Rotate", systemImage: "rotate.right")
        }
        .disabled(!hasVisualSelection)
      } label: {
        HStack(spacing: 1) {
          Image(systemName: "square.on.square.squareshape.controlhandles")
            .font(.system(size: 12, weight: .regular))
          Image(systemName: "chevron.down")
            .font(.system(size: 7, weight: .bold))
        }
        .foregroundStyle(hasVisualSelection ? MacTheme.textSecondary : MacTheme.textMuted.opacity(0.45))
        .frame(width: 32, height: 24)
        .contentShape(Rectangle())
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .menuIndicator(.hidden)
      .fixedSize()
      .disabled(!hasVisualSelection)
      .help("Freeze, Reverse, Mirror, Rotate")
      .accessibilityLabel("Clip actions")
      .accessibilityIdentifier("mac.timeline.clipActionsMenu")
      toolbarIcon("plus.square.on.square", help: "Duplicate (⌘D)", disabled: !hasSelection) { model.duplicateActiveSelection() }
      toolbarIcon("crop", help: "Crop Selected", disabled: !hasVisualSelection, action: actions.crop)
      PlayheadReader(model: model) { t in
        toolbarToggle("bookmark.fill",
                      active: desktop.markers.contains(where: { abs($0.time - t) <= 0.15 }),
                      help: "Add / Remove Marker (M)") {
          let added = desktop.toggleMarker(at: model.time)
          model.show(added ? "Marker added" : "Marker removed", for: 1.1)
        }
      }
      // (a view of its own: whether what's selected has keyframes reads the edit, which mustn't work the timeline's frame
      // out again on every step of a drag)
      MacKeyframeGraphToggle(model: model, action: actions.openGraphs)

      Spacer(minLength: 8)

      // Right cluster: Mic (Record), Main Track Magnet, Auto Snapping, Preview Axis, Fit, Zoom Slider
      toolbarToggle("mic.fill",
                    active: desktop.showVoiceoverHUD || model.recordingFrom != nil,
                    help: "Record Voiceover") {
        if !model.laneShape.noPieces || desktop.showVoiceoverHUD {
          actions.openRecord()
        }
      }
      .opacity(model.laneShape.noPieces && !desktop.showVoiceoverHUD ? 0.45 : 1)

      // Main Track Magnet toggle (OFF = real silent black gaps; right-click to Close All Gaps)
      toolbarToggle("rectangle.arrowtriangle.2.inward", active: desktop.mainTrackMagnet, help: "Main Track Magnet — turn off to leave gaps on Main Track") {
        desktop.mainTrackMagnet.toggle()
        model.mainTrackMagnet = desktop.mainTrackMagnet
        model.show(desktop.mainTrackMagnet ? "Main track magnet on" : "Main track magnet off (gaps enabled)", for: 1.4)
      }
      .contextMenu {
        Button(desktop.mainTrackMagnet ? "Turn Magnet Off (Allow Gaps)" : "Turn Magnet On") {
          desktop.mainTrackMagnet.toggle()
          model.mainTrackMagnet = desktop.mainTrackMagnet
        }
        if model.laneShape.hasGaps && !model.isRowLocked(.main, row: 0) {
          Divider()
          Button("Close All Gaps") { model.closeAllGaps() }
        }
      }

      // Track Linkage toggle (moves attached upper layers & SFX with Main Track edits)
      toolbarToggle("link", active: desktop.linkageEnabled, help: "Track Linkage — move attached layers with Main Track") {
        desktop.linkageEnabled.toggle()
        model.linkageEnabled = desktop.linkageEnabled
        model.show(desktop.linkageEnabled ? "Track linkage on" : "Track linkage off", for: 1.2)
      }

      // Auto Snapping toggle (N)
      Button {
        model.snappingEnabled.toggle()
        model.show(model.snappingEnabled ? "Auto snapping on" : "Auto snapping off", for: 1.2)
      } label: {
        MagnetIcon()
          .stroke(model.snappingEnabled ? MacTheme.accentText : MacTheme.textSecondary,
                  style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
          .frame(width: 12, height: 12)
          .frame(width: 26, height: 24)
          .background(model.snappingEnabled ? MacTheme.toggleWell : Color.clear, in: RoundedRectangle(cornerRadius: 5))
      }
      .buttonStyle(.plain)
      .help("Auto Snapping (N)")
      .accessibilityLabel("Auto snapping")
      .accessibilityIdentifier("mac.snappingToggle")

      // Preview Axis / Hover Skimming toggle (S) — always active in Split mode
      Button {
        guard desktop.tool != .blade else {
          model.show("Couldn't turn off preview axis in split mode", for: 1.5)
          return
        }
        desktop.skimEnabled.toggle()
        if !desktop.skimEnabled, let back = desktop.skimReturnTime {
          desktop.skimReturnTime = nil; desktop.skimTime = nil
          if !model.playing { model.scrub(to: min(model.cut.videoLength, max(0, back))) }
        } else if !desktop.skimEnabled {
          desktop.skimTime = nil; desktop.skimReturnTime = nil
        }
        model.show(desktop.skimEnabled ? "Turn on preview axis" : "Turn off preview axis", for: 1.2)
      } label: {
        let axisOn = desktop.skimEnabled || desktop.tool == .blade
        PreviewAxisIcon()
          .stroke(axisOn ? MacTheme.accentText : MacTheme.textSecondary,
                  style: StrokeStyle(lineWidth: 1.45, lineCap: .round, lineJoin: .round))
          .frame(width: 13, height: 13)
          .frame(width: 26, height: 24)
          .background(axisOn ? MacTheme.toggleWell : Color.clear, in: RoundedRectangle(cornerRadius: 5))
      }
      .buttonStyle(.plain)
      .help(desktop.skimEnabled || desktop.tool == .blade ? "Turn off preview axis (S)" : "Turn on preview axis (S)")
      .accessibilityLabel("Preview axis")
      .accessibilityIdentifier("mac.skimToggle")
      .contextMenu {
        Button(desktop.skimEnabled ? "Turn Off Preview Axis (S)" : "Turn On Preview Axis (S)") {
          guard desktop.tool != .blade else {
            model.show("Couldn't turn off preview axis in split mode", for: 1.5)
            return
          }
          desktop.skimEnabled.toggle()
          if !desktop.skimEnabled, let back = desktop.skimReturnTime {
            desktop.skimReturnTime = nil; desktop.skimTime = nil
            if !model.playing { model.scrub(to: min(model.cut.videoLength, max(0, back))) }
          }
        }
      }

      // Timeline View Settings (Applies Track Height & Waveform Size across all video tracks + Audio Level Meter)
      let activeOvRows = min(TimelineStrip.clipOverlayRowsShown, model.laneShape.clipOverlays)
      Menu {
        Menu("Track height (all tracks)") {
          ForEach(MacTrackHeight.allCases) { th in
            let allMatch = desktop.trackHeight == th && (0..<activeOvRows).allSatisfy { desktop.trackHeight(forOverlayRow: $0) == th }
            Button {
              desktop.trackHeight = th
              model.desktopTrackHeight = th
              for r in 0..<TimelineStrip.clipOverlayRowsShown {
                desktop.overlayTrackHeights[r] = th
                model.desktopOverlayTrackHeights[r] = th
              }
              model.show("All track heights: \(th.rawValue)", for: 1.2)
            } label: {
              if allMatch {
                Label(th.rawValue, systemImage: "checkmark")
              } else {
                Text(th.rawValue)
              }
            }
          }
        }
        Menu("Audio waveform size (all tracks)") {
          ForEach(MacWaveformSize.allCases) { sz in
            let allMatch = desktop.waveformSize == sz && (0..<activeOvRows).allSatisfy { desktop.waveformSize(forOverlayRow: $0) == sz }
            Button {
              desktop.waveformSize = sz
              model.desktopWaveformSize = sz
              model.desktopWaveformHeight = sz.stripHeight
              for r in 0..<TimelineStrip.clipOverlayRowsShown {
                desktop.overlayWaveformSizes[r] = sz
                model.desktopOverlayWaveformSizes[r] = sz
              }
              model.show("All waveforms: \(sz.rawValue)", for: 1.2)
            } label: {
              if allMatch {
                Label(sz.rawValue, systemImage: "checkmark")
              } else {
                Text(sz.rawValue)
              }
            }
          }
        }
        Divider()
        Button {
          desktop.showMeters.toggle()
        } label: {
          Label(desktop.showMeters ? "Hide Audio Level Meter" : "Show Audio Level Meter",
                systemImage: desktop.showMeters ? "checkmark" : "chart.bar.fill")
        }
      } label: {
        Image(systemName: "ellipsis.circle")
          .font(.system(size: 12, weight: .medium))
          .foregroundStyle(MacTheme.textSecondary)
          .frame(width: 26, height: 24)
          .contentShape(Rectangle())
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .help("Timeline View Settings (Track Height, Waveform Size & Audio Meter)")

      // Zoom to Fit (⇧Z)
      toolbarIcon("arrow.left.and.right.text.vertical", help: "Zoom to Fit (⇧Z)", disabled: model.laneShape.noPieces) {
        fitTimeline(viewportWidth: viewportWidth)
      }

      HStack(spacing: 4) {
        toolbarIcon("minus.circle", help: "Zoom Out (⌘-)", disabled: false) {
          setZoomAnchored(to: TimelineZoom.stepped(model.pps, in: false, range: TimelineZoom.desktopRange), atX: model.stripX(at: model.time), viewportWidth: viewportWidth)
        }
        InspectorSlider(value: zoomSliderBinding, range: 0...1, tint: MacTheme.textSecondary, onEditingChanged: { editing in
          if !editing { model.commitDesktopZoom() }
        })
          .frame(width: 92)
          .help("Timeline Zoom")
        toolbarIcon("plus.circle", help: "Zoom In (⌘=)", disabled: false) {
          setZoomAnchored(to: TimelineZoom.stepped(model.pps, in: true, range: TimelineZoom.desktopRange), atX: model.stripX(at: model.time), viewportWidth: viewportWidth)
        }
      }
    }
    .padding(.horizontal, 10)
    .frame(height: Self.toolbarHeight)
    .background(MacTheme.panelBg)
  }

  private var hasSelection: Bool {
    desktop.marqueeTotalCount > 0 || model.selected != nil || model.selectedTrack != nil || model.selectedText != nil
      || model.selectedOverlay != nil || model.selectedClipOverlay != nil
      || model.selectedCaption != nil || model.selectedBlock != nil
      || model.selectedCompoundID != nil
      || !model.multiCaptions.isEmpty
  }

  private var marqueeRect: CGRect? {
    guard let startCX = marqueeStartContentX, let startY = marqueeStartY, let cur = marqueeCurrentViewport else { return nil }
    let ax = startCX - model.desktopScrollX
    let bx = max(0, min(viewportWidth, cur.x))
    let visX0 = max(0, min(ax, bx))
    let visX1 = min(viewportWidth, max(ax, bx))
    let visY0 = min(startY, cur.y)
    let visY1 = max(startY, cur.y)
    return CGRect(x: visX0, y: visY0, width: max(0, visX1 - visX0), height: max(0, visY1 - visY0))
  }

  private func startMarqueeAutoScroll() {
    interaction.marqueeAutoScrollTask?.cancel()
    interaction.marqueeAutoScrollTask = Task { @MainActor in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(16))
        guard !Task.isCancelled else { break }
        guard desktop.tool == .select,
              model.desktopClipDrag == nil,
              marqueeStartContentX != nil,
              let cur = marqueeCurrentViewport else {
          stopMarqueeSelectionDrag()
          break
        }
        let w = viewportWidth
        let edgeZone: CGFloat = 56
        var delta: CGFloat = 0
        if cur.x < edgeZone {
          let intensity = min(1.8, (edgeZone - cur.x) / edgeZone)
          delta = -max(3.5, intensity * 18)
        } else if cur.x > w - edgeZone {
          let intensity = min(1.8, (cur.x - (w - edgeZone)) / edgeZone)
          delta = max(3.5, intensity * 18)
        }
        if delta != 0 {
          let prev = model.desktopScrollX
          let next = min(max(0, prev + delta), maxScrollX(viewportWidth: w))
          if abs(next - prev) > 0.1 {
            model.desktopScrollX = next
            refreshMarqueeSelection()
          }
        }
      }
    }
  }

  /// The box selection starting at `start` (strip points): the parked playhead back from a skim, the single selection
  /// and an open transition's panel let go, the box drawn from there (a pointer's drag, or a held press's).
  private func beginMarquee(at start: CGPoint) {
    if let back = desktop.skimReturnTime {
      desktop.skimReturnTime = nil; desktop.skimTime = nil
      if !model.playing { model.scrub(to: min(model.cut.videoLength, max(0, back))) }
    } else {
      desktop.skimTime = nil
    }
    marqueeStartContentX = start.x + model.desktopScrollX
    marqueeStartY = start.y
    model.selected = nil; model.selectedTrack = nil; model.selectedText = nil
    model.selectedOverlay = nil; model.selectedClipOverlay = nil; model.selectedCompoundID = nil
    if model.transitionCut != nil { model.closeTransition() }   // (a box selection takes the panel from an open transition)
    model.selectedCaption = nil
    startMarqueeAutoScroll()
  }

  /// Select All from the Mac's right-click menu, as ⌘A.
  private func selectAllFromMenu() {
    let all = model.selectAllTimelineItems()
    mirrorModelMarquee()
    model.show(all > 0 ? "Selected \(all) item\(all == 1 ? "" : "s")" : "Nothing to select", for: 1.2)
  }

  /// The model's marquee selection shown on the timeline (the editor mirrors it too, a moment later).
  private func mirrorModelMarquee() {
    desktop.marqueePieces = model.marqueePieces; desktop.marqueeClipOverlays = model.marqueeClipOverlays
    desktop.marqueeTracks = model.marqueeTracks; desktop.marqueeTexts = model.marqueeTexts
    desktop.marqueeOverlays = model.marqueeOverlays
  }

  private func stopMarqueeSelectionDrag() {
    interaction.marqueeAutoScrollTask?.cancel()
    interaction.marqueeAutoScrollTask = nil
    marqueeStartContentX = nil
    marqueeStartY = nil
    marqueeCurrentViewport = nil
    interaction.marqueeRejected = false
  }

  private func refreshMarqueeSelection() {
    guard let startCX = marqueeStartContentX, let startY = marqueeStartY, let cur = marqueeCurrentViewport else { return }
    let curCX = max(0, min(viewportWidth, cur.x)) + model.desktopScrollX
    let contentRect = CGRect(
      x: min(startCX, curCX),
      y: min(startY, cur.y),
      width: abs(curCX - startCX),
      height: abs(cur.y - startY)
    )
    updateMarqueeSelection(contentRect: contentRect)
  }

  /// Checks whether a strip-space point lands on an existing main clip, overlay, FX, audio, text, caption, or sticker
  /// block so marquee box drags only start on empty timeline background.
  private func pointHitsBlock(_ pt: CGPoint) -> Bool {
    guard pt.y >= Self.rulerHeight else { return false }
    let dl = DesktopTrackLayout(model: model, viewportHeight: viewportHeight)
    if dl.inlineKeyframeH > 0 && pt.y >= dl.inlineKeyframeY && pt.y <= dl.inlineKeyframeY + dl.inlineKeyframeH {
      return true
    }
    if model.activeCompoundID == nil && !model.displayedCompounds.isEmpty {
      for item in MacCompoundClipBlock.layoutFrames(compounds: model.displayedCompounds, model: model, layout: dl) {
        if item.rect.insetBy(dx: -4, dy: -2).contains(pt) { return true }
      }
    }
    let hidden = model.compoundHiddenMembers
    let activeMembers = model.activeCompoundMembers
    let clipHeight: CGFloat = dl.mainClipHeight
    let starts = model.displayStarts
    // (a selected clip is drawn a few points taller than the track: a press on its rim is the clip's, not empty space)
    if pt.y >= dl.clipsTop - 6 && pt.y <= dl.clipsTop + clipHeight + 6 {
      for (i, p) in model.cut.pieces.enumerated() where starts.indices.contains(i) && !p.isGap {
        if let a = activeMembers { guard a.pieces.contains(i) else { continue } }
        else if hidden.pieces.contains(i) { continue }
        let x0 = model.stripX(at: starts[i]), x1 = model.stripX(at: starts[i] + p.length)
        if pt.x >= x0 - 4 && pt.x <= x1 + 4 { return true }
      }
    }
    let ovRows = model.cut.clipOverlayRows
    for (j, o) in model.cut.clipOverlays.enumerated() where ovRows.indices.contains(j) {
      if let a = activeMembers { guard a.clipOverlays.contains(j) else { continue } }
      else if hidden.clipOverlays.contains(j) { continue }
      let y0 = dl.overlayRowY(ovRows[j])
      let r = CGRect(x: model.stripX(at: o.from), y: y0, width: max(24, o.length * model.pps), height: dl.overlayBlockHeight(for: ovRows[j]))
      if r.insetBy(dx: -4, dy: -2).contains(pt) { return true }
    }
    if dl.effectRowsTotal > 0 {
      let eRows = BlockLanes.desktopEffectRows(model).rows
      for (j, e) in model.cut.creatorEffects.enumerated() where eRows.indices.contains(j) {
        let y0 = dl.effectRowY(eRows[j])
        let r = CGRect(x: model.stripX(at: e.from), y: y0, width: max(24, (e.to - e.from) * model.pps), height: BlockLanes.blockHeight)
        if r.insetBy(dx: -4, dy: -2).contains(pt) { return true }
      }
    }
    if dl.filtersH > 0 {
      let fRows = model.cut.filterRows
      for (j, f) in model.cut.filterBlocks.enumerated() where fRows.indices.contains(j) {
        let y0 = dl.filterRowY(fRows[j])
        let r = CGRect(x: model.stripX(at: f.from), y: y0, width: max(24, (f.to - f.from) * model.pps), height: BlockLanes.blockHeight)
        if r.insetBy(dx: -4, dy: -2).contains(pt) { return true }
      }
    }
    if dl.graphicsH > 0 {
      let gRows = model.cut.graphicRows
      for (j, g) in model.cut.graphicClips.enumerated() where gRows.indices.contains(j) {
        let y0 = dl.graphicRowY(gRows[j])
        let r = CGRect(x: model.stripX(at: g.from), y: y0, width: max(24, (g.to - g.from) * model.pps), height: BlockLanes.blockHeight)
        if r.insetBy(dx: -4, dy: -2).contains(pt) { return true }
      }
    }
    let trackRows = model.cut.trackRows
    for (j, t) in model.cut.tracks.enumerated() where trackRows.indices.contains(j) {
      if let a = activeMembers { guard a.tracks.contains(j) else { continue } }
      else if hidden.tracks.contains(j) { continue }
      let y0 = dl.audioRowY(trackRows[j])
      let r = CGRect(x: model.stripX(at: t.from), y: y0, width: max(24, t.length * model.pps), height: DesktopTrackLayout.compactBlockHeight)
      if r.insetBy(dx: -4, dy: -2).contains(pt) { return true }
    }
    let textRows = model.cut.textRows
    for (j, t) in model.cut.texts.enumerated() where textRows.indices.contains(j) {
      if let a = activeMembers { guard a.texts.contains(j) else { continue } }
      else if hidden.texts.contains(j) { continue }
      let y0 = dl.textRowY(textRows[j])
      let r = CGRect(x: model.stripX(at: t.from), y: y0, width: max(24, t.length * model.pps), height: DesktopTrackLayout.compactBlockHeight)
      if r.insetBy(dx: -4, dy: -2).contains(pt) { return true }
    }
    let captionRows = model.captionRows
    for (j, c) in model.captionLines.enumerated() where captionRows.indices.contains(j) {
      let y0 = dl.captionRowY(captionRows[j])
      let r = CGRect(x: model.stripX(at: c.start), y: y0, width: max(16, c.length * model.pps), height: DesktopTrackLayout.compactBlockHeight)
      if r.insetBy(dx: -4, dy: -2).contains(pt) { return true }
    }
    let stickerRows = model.cut.overlayRows
    for (j, o) in model.cut.overlays.enumerated() where stickerRows.indices.contains(j) {
      if let a = activeMembers { guard a.stickers.contains(j) else { continue } }
      else if hidden.stickers.contains(j) { continue }
      let y0 = dl.stickerRowY(stickerRows[j])
      let r = CGRect(x: model.stripX(at: o.from), y: y0, width: max(24, o.length * model.pps), height: DesktopTrackLayout.compactBlockHeight)
      if r.insetBy(dx: -4, dy: -2).contains(pt) { return true }
    }
    return false
  }

  /// Updates marquee-selected pieces, overlay clips, audio tracks, texts, and stickers intersecting the content-space drag rectangle.
  private func updateMarqueeSelection(contentRect rect: CGRect) {
    let dl = DesktopTrackLayout(model: model, viewportHeight: viewportHeight)
    let clipHeight: CGFloat = dl.mainClipHeight
    let starts = model.displayStarts
    let scrollX = model.desktopScrollX

    let hidden = model.compoundHiddenMembers
    let activeMembers = model.activeCompoundMembers
    func allowed(_ piece: Int) -> Bool {
      if let a = activeMembers { return a.pieces.contains(piece) }
      return !hidden.pieces.contains(piece)
    }
    func allowedOverlay(_ j: Int) -> Bool {
      if let a = activeMembers { return a.clipOverlays.contains(j) }
      return !hidden.clipOverlays.contains(j)
    }
    func allowedTrack(_ j: Int) -> Bool {
      if let a = activeMembers { return a.tracks.contains(j) }
      return !hidden.tracks.contains(j)
    }
    func allowedText(_ j: Int) -> Bool {
      if let a = activeMembers { return a.texts.contains(j) }
      return !hidden.texts.contains(j)
    }
    func allowedSticker(_ j: Int) -> Bool {
      if let a = activeMembers { return a.stickers.contains(j) }
      return !hidden.stickers.contains(j)
    }

    var pieces: Set<Int> = []
    for (i, p) in model.cut.pieces.enumerated() where starts.indices.contains(i) && !p.isGap && allowed(i) {
      let r = CGRect(x: model.stripX(at: starts[i]) + scrollX, y: dl.clipsTop, width: max(2, p.length * model.pps), height: clipHeight)
      if r.maxY > Self.rulerHeight && rect.intersects(r) { pieces.insert(i) }
    }

    let ovRows = model.cut.clipOverlayRows
    var clipOverlays: Set<Int> = []
    for (j, o) in model.cut.clipOverlays.enumerated() where ovRows.indices.contains(j) && allowedOverlay(j) {
      let rowIdx = min(ovRows[j], TimelineStrip.clipOverlayRowsShown - 1)
      let y0 = dl.overlayRowY(rowIdx)
      let r = CGRect(x: model.stripX(at: o.from) + scrollX, y: y0, width: max(24, o.length * model.pps), height: dl.overlayBlockHeight(for: rowIdx))
      if r.maxY > Self.rulerHeight && rect.intersects(r) { clipOverlays.insert(j) }
    }

    let trackRows = model.cut.trackRows
    var tracks: Set<Int> = []
    for (j, t) in model.cut.tracks.enumerated() where trackRows.indices.contains(j) && allowedTrack(j) {
      let y0 = dl.audioRowY(min(trackRows[j], DesktopTrackLayout.maxCompactRows - 1))
      let r = CGRect(x: model.stripX(at: t.from) + scrollX, y: y0, width: max(24, t.length * model.pps), height: DesktopTrackLayout.compactBlockHeight)
      if r.maxY > Self.rulerHeight && rect.intersects(r) { tracks.insert(j) }
    }

    let textRows = model.cut.textRows
    var texts: Set<Int> = []
    for (j, t) in model.cut.texts.enumerated() where textRows.indices.contains(j) && allowedText(j) {
      let y0 = dl.textRowY(min(textRows[j], DesktopTrackLayout.maxCompactRows - 1))
      let r = CGRect(x: model.stripX(at: t.from) + scrollX, y: y0, width: max(24, t.length * model.pps), height: DesktopTrackLayout.compactBlockHeight)
      if r.maxY > Self.rulerHeight && rect.intersects(r) { texts.insert(j) }
    }

    let stickerRows = model.cut.overlayRows
    var stickers: Set<Int> = []
    for (j, o) in model.cut.overlays.enumerated() where stickerRows.indices.contains(j) && allowedSticker(j) {
      let y0 = dl.stickerRowY(min(stickerRows[j], DesktopTrackLayout.maxCompactRows - 1))
      let r = CGRect(x: model.stripX(at: o.from) + scrollX, y: y0, width: max(24, o.length * model.pps), height: DesktopTrackLayout.compactBlockHeight)
      if r.maxY > Self.rulerHeight && rect.intersects(r) { stickers.insert(j) }
    }

    // the captions under the box are picked beside the marquee (not counted in it: Group and Duplicate keep their meaning)
    var captions: Set<String> = []
    if activeMembers == nil {
      let captionRows = model.captionRows
      for (j, c) in model.captionLines.enumerated() where captionRows.indices.contains(j) {
        let y0 = dl.captionRowY(captionRows[j])
        let r = CGRect(x: model.stripX(at: c.start) + scrollX, y: y0, width: max(16, c.length * model.pps), height: DesktopTrackLayout.compactBlockHeight)
        if r.maxY > Self.rulerHeight && rect.intersects(r) { captions.insert(c.key) }
      }
    }
    model.setDesktopCaptionPicks(captions)

    desktop.marqueePieces = pieces
    desktop.marqueeClipOverlays = clipOverlays
    desktop.marqueeTracks = tracks
    desktop.marqueeTexts = texts
    desktop.marqueeOverlays = stickers
    model.marqueePieces = pieces
    model.marqueeClipOverlays = clipOverlays
    model.marqueeTracks = tracks
    model.marqueeTexts = texts
    model.marqueeOverlays = stickers
  }

  /// Selects every timeline item to the left (`[` Select Leftward) or right (`]` Select Rightward) of `time`.
  private func selectDirectionally(at t: Double, leftward: Bool) {
    model.selectDesktopItems(from: t, leftward: leftward)
    mirrorModelMarquee()
    let total = desktop.marqueeTotalCount
    if total > 0 {
      model.show("Selected \(total) item\(total == 1 ? "" : "s") \(leftward ? "leftward" : "rightward")", for: 1.4)
    } else {
      model.show("No items \(leftward ? "leftward" : "rightward")", for: 1.2)
    }
  }

  private var zoomSliderBinding: Binding<Double> {
    let lo = log(TimelineZoom.desktopRange.lowerBound), hi = log(TimelineZoom.desktopRange.upperBound)
    return Binding(
      get: { (log(TimelineZoom.clamped(model.desktopLiveZoom?.to ?? model.pps, in: TimelineZoom.desktopRange)) - lo) / (hi - lo) },
      set: { v in
        let next = exp(lo + v * (hi - lo))
        let anchorX = min(max(0, model.stripX(at: model.time)), viewportWidth)
        model.liveDesktopZoom(to: next, atX: anchorX)
      }
    )
  }

  private func toolModePill(_ mode: MacTimelineTool, icon: String, title: String) -> some View {
    let on = desktop.tool == mode
    return Button {
      let next: MacTimelineTool = (mode == .blade && desktop.tool == .blade) ? .select : mode
      desktop.tool = next
      if next == .select { MacCursor.set(.arrow) }
    } label: {
      Image(systemName: icon)
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(on ? MacTheme.accentText : MacTheme.textSecondary)
        .frame(width: 24, height: 20)
        .background(on ? MacTheme.panelBg : Color.clear, in: RoundedRectangle(cornerRadius: 4))
    }
    .buttonStyle(.plain)
    .help(title)
    .accessibilityIdentifier("mac.tool.\(mode.rawValue)")
  }

  private func toolbarIcon(_ symbol: String, help: String, disabled: Bool, id: String? = nil, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 12.5, weight: .regular))
        .foregroundStyle(disabled ? MacTheme.textMuted.opacity(0.45) : MacTheme.textSecondary)
        .frame(width: 26, height: 24)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .help(help)
    .accessibilityIdentifier(id ?? "")
  }

  private func toolbarToggle(_ symbol: String, active: Bool, help: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(active ? MacTheme.accentText : MacTheme.textSecondary)
        .frame(width: 26, height: 24)
        .background(active ? MacTheme.toggleWell : Color.clear, in: RoundedRectangle(cornerRadius: 5))
    }
    .buttonStyle(.plain)
    .help(help)
  }

  private var toolbarDivider: some View {
    Rectangle().fill(MacTheme.subtleLine).frame(width: 1, height: 14).padding(.horizontal, 2)
  }

  // MARK: - Classic Desktop Scroll & Cursor-Anchored Zoom Math

  private func maxScrollX(viewportWidth w: CGFloat) -> CGFloat {
    MacTimelineHScrollbar.maxScrollX(contentSeconds: model.desktopContentLength, pps: model.pps, viewportWidth: w)
  }

  private func clampScroll(viewportWidth w: CGFloat) {
    model.desktopScrollX = min(max(0, model.desktopScrollX), maxScrollX(viewportWidth: w))
  }

  private func scrollTimeline(by deltaX: CGFloat, viewportWidth w: CGFloat) {
    model.desktopScrollX = min(max(0, model.desktopScrollX + deltaX), maxScrollX(viewportWidth: w))
  }

  private func zoomAnchored(by scrollDelta: CGFloat, atX cursorX: CGFloat, viewportWidth w: CGFloat) {
    let next = TimelineZoom.scrolled(model.desktopLiveZoom?.to ?? model.pps, by: Double(scrollDelta), range: TimelineZoom.desktopRange)
    model.liveDesktopZoom(to: next, atX: cursorX)
  }

  private func setZoomAnchored(to nextPPS: Double, atX anchorX: CGFloat, viewportWidth w: CGFloat) {
    model.commitDesktopZoom()
    let clamped = TimelineZoom.clamped(nextPPS, in: TimelineZoom.desktopRange)
    let tAtAnchor = max(0, model.stripTime(at: anchorX))
    model.pps = clamped
    let newScroll = TimelineEditorModel.desktopLeading + CGFloat(tAtAnchor * clamped) - anchorX
    model.desktopScrollX = min(max(0, newScroll), maxScrollX(viewportWidth: w))
  }

  private func fitTimeline(viewportWidth w: CGFloat) {
    model.zoomToFit()
    model.desktopScrollX = 0
  }

  private func handleTimelineHoverMove(_ pt: CGPoint, width w: CGFloat) {
    let now = CACurrentMediaTime()
    // Never hover-skim while dragging clips, marquee-selecting, dragging/hovering the bottom scrollbar, or actively scrolling
    guard model.desktopClipDrag == nil && marqueeStartContentX == nil && !interaction.scrollbarDragging
      && pt.y < viewportHeight - 14 && (now - interaction.lastScrollActivity) >= 0.18 else {
      interaction.skimThrottleTask?.cancel()
      interaction.skimThrottleTask = nil
      if desktop.hoverX != nil { desktop.hoverX = nil }
      if desktop.hoverTime != nil { desktop.hoverTime = nil }
      return
    }
    let clampedX = max(0, min(w, pt.x))
    let unclampedT = model.stripTime(at: clampedX)
    let maxSpan = max(model.cut.videoLength, model.cut.duration)
    // Hide the preview axis when hovering in the left margin before 00:00 or out in empty space past the timeline end
    guard maxSpan > 0 && unclampedT >= -0.01 && unclampedT <= maxSpan + 0.05 else {
      handleTimelineHoverExit()
      return
    }
    let rawT = max(0, min(maxSpan, unclampedT))
    if abs(clampedX - (desktop.hoverX ?? -999)) > 0.25 {
      desktop.hoverX = clampedX
    }
    if abs(rawT - (desktop.hoverTime ?? -999)) > 0.002 {
      desktop.hoverTime = rawT
    }
    // Split mode ALWAYS skims the Player so you see the exact frame under the blade before slicing
    let canSkim = (desktop.tool == .blade || desktop.skimEnabled)
      && !model.playing && model.cut.videoLength > 0 && desktop.previewingSourceClip == nil
    if canSkim {
      if desktop.skimReturnTime == nil { desktop.skimReturnTime = model.time }
      let parkedPlayhead = desktop.skimReturnTime ?? model.time
      let targetT = desktop.tool == .blade
        ? min(model.cut.videoLength, max(0, model.bladeSnappedTime(rawT, parkedPlayhead: parkedPlayhead).time))
        : min(model.cut.videoLength, rawT)
      let q = min(model.cut.videoLength, max(0, (targetT * 100.0).rounded() / 100.0))
      if abs(q - (desktop.skimTime ?? -1)) > 0.0005 || desktop.skimTime == nil {
        desktop.skimTime = q
        interaction.skimThrottleTask?.cancel()
        if now - interaction.lastSkimSeekAt >= 0.032 {
          interaction.lastSkimSeekAt = now
          model.scrub(to: q, fast: true)
        } else {
          let scheduledTime = model.time
          let waitMs = max(8, Int(((0.032 - (now - interaction.lastSkimSeekAt)) * 1000).rounded()))
          interaction.skimThrottleTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(waitMs))
            guard !Task.isCancelled, let latest = desktop.skimTime, !model.playing,
                  model.time == scheduledTime, desktop.hoverX != nil,
                  (desktop.skimEnabled || desktop.tool == .blade),
                  model.desktopClipDrag == nil, marqueeStartContentX == nil, !interaction.scrollbarDragging else { return }
            interaction.lastSkimSeekAt = CACurrentMediaTime()
            model.scrub(to: latest, fast: true)
          }
        }
      }
    }
  }

  private func handleTimelineHoverExit() {
    interaction.skimThrottleTask?.cancel()
    interaction.skimThrottleTask = nil
    if desktop.hoverX != nil { desktop.hoverX = nil }
    if desktop.hoverTime != nil { desktop.hoverTime = nil }
    if let back = desktop.skimReturnTime {
      desktop.skimReturnTime = nil
      desktop.skimTime = nil
      if !model.playing && model.desktopClipDrag == nil {
        model.scrub(to: min(model.cut.videoLength, max(0, back)))
      }
    }
  }
}

// MARK: - Isolated Scroll / Snap / Drag Overlay Hosts (prevent 120Hz MacDesktopTimeline.body invalidation)

private struct MacDesktopCompoundBlocksOverlay: View {
  let model: TimelineEditorModel
  let layout: DesktopTrackLayout
  let width: CGFloat
  let height: CGFloat

  var body: some View {
    let frames = MacCompoundClipBlock.layoutFrames(compounds: model.displayedCompounds, model: model, layout: layout)
    ZStack(alignment: .topLeading) {
      ForEach(frames, id: \.compound.id) { item in
        if item.rect.maxX >= -20 && item.rect.minX <= width + 20 {
          MacCompoundClipBlock(
            model: model,
            compound: item.compound,
            members: item.members,
            width: item.rect.width,
            height: item.rect.height,
            selected: model.selectedCompoundID == item.compound.id
          )
          .offset(x: item.rect.minX, y: item.rect.minY)
        }
      }
    }
    .frame(width: width, height: height, alignment: .topLeading)
    .mask(alignment: .topLeading) {
      Rectangle()
        .frame(width: width, height: max(0, height - TimelineEditorModel.rulerHeight))
        .offset(y: TimelineEditorModel.rulerHeight)
    }
  }
}

private struct MacDesktopSnapLineOverlay: View {
  let model: TimelineEditorModel
  let width: CGFloat
  let height: CGFloat

  var body: some View {
    if let s = model.snapLine {
      let sx = model.stripX(at: s)
      if sx >= -2 && sx <= width + 2 {
        Rectangle()
          .fill(MacTheme.accent.opacity(0.9))
          .frame(width: 1, height: max(0, height - TimelineEditorModel.rulerHeight))
          .offset(x: sx, y: TimelineEditorModel.rulerHeight)
          .allowsHitTesting(false)
      }
    }
  }
}

private struct MacDesktopClipDragGhostHost: View {
  let model: TimelineEditorModel
  let viewportWidth: CGFloat
  let viewportHeight: CGFloat

  var body: some View {
    if let ghost = model.desktopClipDrag {
      MacClipDragGhostOverlay(model: model, ghost: ghost, viewportWidth: viewportWidth, viewportHeight: viewportHeight)
    }
  }
}

enum MacTimelineLanes {
  /// Scrolls the lanes up or down by `dy` points (positive: toward the top) when they're taller than the timeline.
  /// False when everything fits, so a mouse wheel can pan sideways instead.
  @MainActor @discardableResult
  static func scrollLanes(model: TimelineEditorModel, by dy: CGFloat, viewportHeight: CGFloat) -> Bool {
    let over = DesktopTrackLayout(model: model, viewportHeight: viewportHeight).overflow
    guard over > 0 else { return false }
    let next = min(max(0, min(model.laneScroll, over) - dy), over)
    if next != model.laneScroll { model.laneScroll = next }
    return true
  }
}

private struct MacTimelineVScrollbarHost: View {
  let model: TimelineEditorModel
  let viewportHeight: CGFloat
  let onScrollActivity: () -> Void

  var body: some View {
    let dl = DesktopTrackLayout(model: model, viewportHeight: viewportHeight)
    MacTimelineVScrollbar(scrollY: dl.scroll, maxScroll: dl.overflow, viewportHeight: viewportHeight) { next in
      onScrollActivity()
      let clamped = min(max(0, next), dl.overflow)
      if clamped != model.laneScroll { model.laneScroll = clamped }
    }
  }
}

/// A thin rounded scrollbar down the right of the desktop timeline: its thumb's height is the share of the lanes
/// showing, and dragging it (or clicking the track) scrolls them up and down. Hidden when every lane fits.
struct MacTimelineVScrollbar: View {
  let scrollY: CGFloat
  let maxScroll: CGFloat
  let viewportHeight: CGFloat
  let onScroll: (CGFloat) -> Void
  @State private var dragStartScroll: CGFloat?
  @State private var hovering = false

  var body: some View {
    if maxScroll > 0.5 {
      GeometryReader { g in
        let trackH = g.size.height
        let t = MacTimelineHScrollbar.thumb(scrollX: scrollY, maxScroll: maxScroll, viewportWidth: viewportHeight, trackW: trackH)
        let isDragging = dragStartScroll != nil
        let active = hovering || isDragging
        let pillW: CGFloat = active ? 8 : 6.5
        ZStack(alignment: .top) {
          Capsule()
            .fill(active ? MacTheme.scrollbarTrackActive : MacTheme.scrollbarTrack)
            .frame(width: pillW)
          Capsule()
            .fill(isDragging ? MacTheme.accentText : (hovering ? MacTheme.scrollbarThumbHover : MacTheme.scrollbarThumb))
            .frame(width: pillW, height: t.width)
            .visualEffect { view, _ in view.offset(y: t.x) }
        }
        .frame(width: g.size.width, height: trackH)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .gesture(
          DragGesture(minimumDistance: 0)
            .onChanged { v in
              let usable = max(1, trackH - t.width)
              if dragStartScroll == nil {
                let onThumb = v.startLocation.y >= t.x && v.startLocation.y <= t.x + t.width
                dragStartScroll = onThumb ? scrollY : min(maxScroll, max(0, (v.startLocation.y - t.width / 2) / usable * maxScroll))
              }
              onScroll((dragStartScroll ?? scrollY) + v.translation.height / usable * maxScroll)
            }
            .onEnded { _ in dragStartScroll = nil }
        )
      }
      .frame(width: 14)
      .onDisappear { dragStartScroll = nil; hovering = false }
      .accessibilityElement()
      .accessibilityLabel("Timeline tracks scroll")
      .accessibilityValue("\(Int((min(1, max(0, scrollY / max(1, maxScroll)))) * 100))%")
      .accessibilityIdentifier("mac.timeline.vScrollbar")
    }
  }
}

private struct MacTimelineHScrollbarHost: View {
  let model: TimelineEditorModel
  let viewportWidth: CGFloat
  let onDragStateChange: (Bool) -> Void
  let onScrollActivity: () -> Void

  var body: some View {
    let maxScroll = MacTimelineHScrollbar.maxScrollX(
      contentSeconds: model.desktopContentLength,
      pps: model.pps,
      viewportWidth: viewportWidth
    )
    if maxScroll > 0.5 {
      MacTimelineHScrollbar(
        scrollX: model.desktopScrollX,
        maxScroll: maxScroll,
        viewportWidth: viewportWidth,
        onDragStateChange: onDragStateChange,
        onScroll: { next in
          onScrollActivity()
          model.desktopScrollX = min(max(0, next), maxScroll)
        }
      )
      .padding(.leading, 4)
      .padding(.trailing, 10)
      .padding(.vertical, 2)
      // a solid band the full width of the timeline, so clips scrolled under the bar don't show through it
      .background(MacTheme.panelBg)
      .overlay(alignment: .top) { Rectangle().fill(MacTheme.hairline).frame(height: 1) }
    }
  }
}

// MARK: - Bottom Horizontal Timeline Scrollbar

/// A thin rounded scrollbar along the bottom of the desktop timeline: its thumb's width is the share of the timeline
/// showing, and dragging it (or clicking the track) pans the timeline sideways. Hidden when everything fits.
struct MacTimelineHScrollbar: View {
  let scrollX: CGFloat
  let maxScroll: CGFloat
  let viewportWidth: CGFloat
  var onDragStateChange: ((Bool) -> Void)? = nil
  let onScroll: (CGFloat) -> Void
  @State private var dragStartScroll: CGFloat?
  @State private var hovering = false
  @GestureState private var dragGestureActive = false

  /// The room past the end of the content: what the scroll range allows and what Zoom to Fit leaves, so a fitted
  /// timeline has nothing left to scroll.
  static let trailingRoom: CGFloat = 160

  /// How far the desktop timeline scrolls sideways: its whole content (every lane, the leading margin and some room
  /// past the end) less what the viewport shows.
  static func maxScrollX(contentSeconds: Double, pps: Double, viewportWidth w: CGFloat) -> CGFloat {
    let contentW = TimelineEditorModel.desktopLeading + CGFloat(max(0, contentSeconds) * pps) + trailingRoom
    return max(0, contentW - w)
  }

  /// The thumb's width and leading offset along a track `trackW` wide.
  static func thumb(scrollX: CGFloat, maxScroll: CGFloat, viewportWidth: CGFloat, trackW: CGFloat) -> (width: CGFloat, x: CGFloat) {
    guard maxScroll > 0, trackW > 0 else { return (trackW, 0) }
    let contentW = viewportWidth + maxScroll
    let w = min(trackW, max(36, trackW * viewportWidth / contentW))
    let frac = min(1, max(0, scrollX / maxScroll))
    return (w, (trackW - w) * frac)
  }

  var body: some View {
    if maxScroll > 0.5 {
      GeometryReader { g in
        let trackW = g.size.width
        let t = Self.thumb(scrollX: scrollX, maxScroll: maxScroll, viewportWidth: viewportWidth, trackW: trackW)
        let isDragging = dragStartScroll != nil
        let active = hovering || isDragging
        let pillH: CGFloat = active ? 8 : 6.5
        ZStack(alignment: .leading) {
          Capsule()
            .fill(active ? MacTheme.scrollbarTrackActive : MacTheme.scrollbarTrack)
            .frame(height: pillH)
          Capsule()
            .fill(isDragging ? MacTheme.accentText : (hovering ? MacTheme.scrollbarThumbHover : MacTheme.scrollbarThumb))
            .frame(width: t.width, height: pillH)
            .visualEffect { view, _ in view.offset(x: t.x) }
        }
        .frame(width: trackW, height: g.size.height)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .gesture(
          DragGesture(minimumDistance: 0)
            .updating($dragGestureActive) { _, state, _ in state = true }
            .onChanged { v in
              let usable = max(1, trackW - t.width)
              if dragStartScroll == nil {
                onDragStateChange?(true)
                // a press on the track outside the thumb jumps the thumb's middle there first
                let onThumb = v.startLocation.x >= t.x && v.startLocation.x <= t.x + t.width
                dragStartScroll = onThumb ? scrollX : min(maxScroll, max(0, (v.startLocation.x - t.width / 2) / usable * maxScroll))
              }
              let base = dragStartScroll ?? scrollX
              onScroll(base + v.translation.width / usable * maxScroll)
            }
            .onEnded { _ in
              dragStartScroll = nil
              onDragStateChange?(false)
            }
        )
        .onChange(of: dragGestureActive) { _, active in
          if !active && dragStartScroll != nil {
            dragStartScroll = nil
            onDragStateChange?(false)
          }
        }
      }
      .frame(height: 14)
      .onDisappear {
        if dragStartScroll != nil { onDragStateChange?(false) }
        dragStartScroll = nil
        hovering = false
      }
      .accessibilityElement()
      .accessibilityLabel("Timeline scroll")
      .accessibilityValue("\(Int((min(1, max(0, scrollX / max(1, maxScroll)))) * 100))%")
      .accessibilityIdentifier("mac.timeline.hScrollbar")
    }
  }
}

// MARK: - Isolated Hover Hairline Overlay (Blade & Preview Axis, prevents 60-120Hz MacDesktopTimeline.body invalidation)

private struct MacTimelineHoverOverlay: View {
  let model: TimelineEditorModel
  let desktop: MacEditorState
  let height: CGFloat

  private var hasAnyTimelineContent: Bool {
    model.cut.videoLength > 0 || !model.cut.pieces.isEmpty || !model.cut.clipOverlays.isEmpty
      || !model.cut.overlays.isEmpty || !model.cut.creatorEffects.isEmpty
      || !model.cut.tracks.isEmpty || !model.cut.texts.isEmpty
  }

  var body: some View {
    if let hx = desktop.hoverX, let ht = desktop.hoverTime, hasAnyTimelineContent {
      if desktop.tool == .blade {
        let parkedPlayhead = (desktop.skimTime != nil ? desktop.skimReturnTime : nil) ?? model.time
        let snapped = model.bladeSnappedTime(ht, parkedPlayhead: parkedPlayhead)
        let tint: Color = snapped.snapped ? MacTheme.accent : Color(red: 0.96, green: 0.34, blue: 0.32)
        ZStack(alignment: .top) {
          Path { p in
            p.move(to: CGPoint(x: 20, y: 0))
            p.addLine(to: CGPoint(x: 20, y: height))
          }
          .stroke(tint.opacity(0.92), style: StrokeStyle(lineWidth: snapped.snapped ? 1.6 : 1.2, dash: snapped.snapped ? [] : [4, 3]))
          Image(systemName: "scissors")
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(snapped.snapped ? MacTheme.accentForeground : .white)
            .padding(.horizontal, 4).padding(.vertical, 2)
            .background(tint, in: Capsule())
            .offset(y: 4)
        }
        .frame(width: 40, height: height, alignment: .top)
        .offset(x: model.stripX(at: snapped.time) - 20)
        .allowsHitTesting(false)
      } else if desktop.tool == .selectLeftward || desktop.tool == .selectRightward {
        let isLeft = desktop.tool == .selectLeftward
        ZStack(alignment: .top) {
          Rectangle()
            .fill(MacTheme.accent.opacity(0.9))
            .frame(width: 1.5, height: height)
          HStack(spacing: 3) {
            Image(systemName: isLeft ? "arrow.left.to.line" : "arrow.right.to.line")
              .font(.system(size: 8.5, weight: .bold))
            Text(isLeft ? "Leftward" : "Rightward")
              .font(.system(size: 8.5, weight: .semibold))
          }
          .foregroundStyle(MacTheme.accentForeground)
          .padding(.horizontal, 6).padding(.vertical, 2)
          .background(MacTheme.accent, in: Capsule())
          .offset(y: 4)
        }
        .frame(width: 96, height: height, alignment: .top)
        .offset(x: hx - 48)
        .allowsHitTesting(false)
      } else if desktop.skimEnabled && model.cut.videoLength > 0 {
        // Subtle 1pt warm-olive/yellow Preview Axis line from top of ruler to bottom of timeline (no ruler-blocking pill)
        Rectangle()
          .fill(Color(red: 0.76, green: 0.71, blue: 0.38).opacity(0.86))
          .frame(width: 1, height: height)
          .offset(x: hx)
          .allowsHitTesting(false)
      }
    }
  }
}

// MARK: - Pinned Open Desktop Time Ruler (Strip-Paged Core Animation Scroll, Zero Per-Pixel Text Layout)

private struct MacDesktopRulerTicksCanvas: View {
  let model: TimelineEditorModel
  let height: CGFloat

  var body: some View {
    StripPageReader(model: model) { page in
      let pps = max(0.001, model.pps)
      let fps = model.cut.fps
      let originX = max(-TimelineEditorModel.desktopLeading, page.lo - 60)
      let endX = max(originX + 1, page.hi + 120)
      let spanW = endX - originX
      let lo = max(0, Double(originX) / pps)
      let hi = max(lo + 1.0, Double(endX) / pps + 1.0)
      let marks = TimelineZoom.marks(from: lo, to: hi, pps: pps, fps: fps)
      Canvas { ctx, size in
        let tickColor = Color(red: 0.424, green: 0.424, blue: 0.424)
        var major = Path()
        var minor = Path()
        for (idx, m) in marks.enumerated() {
          let x = CGFloat(m.t * pps) - originX
          if x >= -30 && x <= size.width + 30 {
            major.move(to: CGPoint(x: x, y: 8))
            major.addLine(to: CGPoint(x: x, y: 19))
            ctx.draw(
              Text(m.label)
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(MacTheme.textSecondary),
              at: CGPoint(x: x + 4, y: 13),
              anchor: .leading
            )
          }
          if idx + 1 < marks.count {
            let nextT = marks[idx + 1].t
            let nextX = CGFloat(nextT * pps) - originX
            let step = (nextT - m.t) / 5.0
            for s in 1..<5 {
              let sx = CGFloat((m.t + step * Double(s)) * pps) - originX
              guard sx >= 0 && sx <= size.width && sx >= x + 40 && sx <= nextX - 5 else { continue }
              minor.move(to: CGPoint(x: sx, y: 12))
              minor.addLine(to: CGPoint(x: sx, y: 17))
            }
          }
        }
        ctx.stroke(major, with: .color(tickColor.opacity(0.85)), lineWidth: 1)
        ctx.stroke(minor, with: .color(tickColor.opacity(0.45)), lineWidth: 1)
      }
      .frame(width: spanW, height: height)
      .offset(x: originX)
      .allowsHitTesting(false)
    }
  }
}

private struct MacDesktopRulerRangeOverlay: View {
  let model: TimelineEditorModel
  @Bindable var desktop: MacEditorState
  let width: CGFloat
  let height: CGFloat

  var body: some View {
    if let r = desktop.effectiveRange(duration: max(model.cut.duration, model.cut.videoLength)) {
      let x0 = model.stripX(at: r.lo)
      let x1 = model.stripX(at: r.hi)
      let clampedX0 = max(-20, min(width + 20, x0))
      let clampedX1 = max(-20, min(width + 20, x1))
      let spanW = max(0, clampedX1 - clampedX0)
      if spanW > 0 && clampedX1 >= 0 && clampedX0 <= width {
        ZStack(alignment: .topLeading) {
          Rectangle()
            .fill(MacTheme.accent.opacity(0.16))
            .frame(width: spanW, height: height)
          Rectangle()
            .fill(MacTheme.accent)
            .frame(width: spanW, height: 2)
          if spanW >= 54 {
            Text(String(format: "%.1fs", r.hi - r.lo))
              .font(.system(size: 9, weight: .semibold).monospacedDigit())
              .foregroundStyle(MacTheme.accentText)
              .padding(.horizontal, 4).padding(.vertical, 1)
              .background(MacTheme.windowBg.opacity(0.82), in: RoundedRectangle(cornerRadius: 3))
              .offset(x: max(4, (spanW - 34) * 0.5), y: height - 14)
          }
        }
        .offset(x: clampedX0, y: 0)
        .allowsHitTesting(false)
      }
      if desktop.inPoint != nil, x0 >= -12 && x0 <= width + 12 {
        rulerRangeHandle(isIn: true, atX: x0, range: r)
      }
      if desktop.outPoint != nil, x1 >= -12 && x1 <= width + 12 {
        rulerRangeHandle(isIn: false, atX: x1, range: r)
      }
    }
  }

  @ViewBuilder
  private func rulerRangeHandle(isIn: Bool, atX x: CGFloat, range: (lo: Double, hi: Double)) -> some View {
    let cap = max(model.cut.duration, model.cut.videoLength)
    ZStack {
      Rectangle()
        .fill(MacTheme.accent)
        .frame(width: 2, height: height)
      RangeBracketIcon(isIn: isIn)
        .stroke(MacTheme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        .frame(width: 7, height: 14)
        .offset(x: isIn ? 3 : -3)
    }
    .frame(width: 14, height: height)
    .contentShape(Rectangle())
    .macCursor(.resizeLeftRight)
    .offset(x: x - 7, y: 0)
    .help(isIn ? "In Point \(TimelineEditor.clock(range.lo)) — drag to adjust" : "Out Point \(TimelineEditor.clock(range.hi)) — drag to adjust")
    .highPriorityGesture(
      DragGesture(minimumDistance: 0, coordinateSpace: .named("strip"))
        .onChanged { g in
          model.pause()
          let rawT = max(0, min(cap, model.stripTime(at: g.location.x)))
          if isIn {
            let maxIn = (desktop.outPoint ?? cap) - 0.03
            desktop.inPoint = max(0, min(maxIn, rawT))
          } else {
            let minOut = (desktop.inPoint ?? 0) + 0.03
            desktop.outPoint = min(cap, max(minOut, rawT))
          }
        }
    )
    .contextMenu {
      Button(isIn ? "Jump to In Point" : "Jump to Out Point") {
        model.pause()
        model.scrub(to: isIn ? range.lo : range.hi)
      }
      Button("Play In to Out (/)") {
        model.playRange(from: range.lo, to: range.hi)
      }
      Button("Ripple Delete Range (⇧⌫)", role: .destructive) {
        if let cr = desktop.effectiveRange(duration: model.cut.duration),
           model.executeRangeDelete(from: cr.lo, to: cr.hi, forceRipple: true) {
          desktop.clearInOut()
        }
      }
      Divider()
      Button("Clear In and Out (⌥X)") {
        desktop.clearInOut()
      }
    }
  }
}

private struct MacDesktopRulerMarkersOverlay: View {
  let model: TimelineEditorModel
  @Bindable var desktop: MacEditorState
  let height: CGFloat

  var body: some View {
    if !desktop.markers.isEmpty {
      MacDesktopStripScrollOffset(model: model) {
        StripPageReader(model: model) { page in
          let pps = model.pps
          ZStack(alignment: .topLeading) {
            ForEach(desktop.markers) { marker in
              let mx = CGFloat(marker.time * pps)
              if mx >= page.lo - 40 && mx <= page.hi + 40 {
                HStack(spacing: 2) {
                  Image(systemName: "bookmark.fill")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(marker.swiftUIColor)
                  if !marker.label.isEmpty && !marker.label.hasPrefix("M") {
                    Text(marker.label)
                      .font(.system(size: 8.5, weight: .semibold))
                      .foregroundStyle(MacTheme.textPrimary)
                      .lineLimit(1)
                      .padding(.horizontal, 3.5).padding(.vertical, 1)
                      .background(marker.swiftUIColor.opacity(0.28), in: RoundedRectangle(cornerRadius: 3))
                  }
                }
                .frame(minWidth: 14, minHeight: 14, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                  desktop.editingMarkerID = marker.id
                }
                .onTapGesture(count: 1) {
                  desktop.previewingSourceClip = nil
                  desktop.skimReturnTime = nil
                  desktop.skimTime = nil
                  model.pause()
                  model.scrub(to: marker.time)
                }
                .popover(isPresented: Binding(
                  get: { desktop.editingMarkerID == marker.id },
                  set: { if !$0 && desktop.editingMarkerID == marker.id { desktop.editingMarkerID = nil } }
                )) {
                  MacMarkerEditPopover(
                    marker: marker,
                    onSave: { name, hex in
                      desktop.updateMarker(marker.id, label: name, colorHex: hex)
                      desktop.editingMarkerID = nil
                    },
                    onDelete: {
                      desktop.removeMarker(marker.id)
                    }
                  )
                }
                .offset(x: mx - 7, y: height - 13)
                .help("\(marker.label.isEmpty ? "Marker" : marker.label) at \(TimelineEditor.clock(marker.time)) — click to jump, double-click to edit")
                .contextMenu {
                  Button("Jump to Marker") {
                    desktop.previewingSourceClip = nil
                    desktop.skimReturnTime = nil
                    desktop.skimTime = nil
                    model.pause()
                    model.scrub(to: marker.time)
                  }
                  Button("Edit Marker…") { desktop.editingMarkerID = marker.id }
                  Divider()
                  Button("Delete Marker", role: .destructive) { desktop.removeMarker(marker.id) }
                }
              }
            }
          }
        }
      }
    }
  }
}

private struct MacDesktopRuler: View {
  let model: TimelineEditorModel
  @Bindable var desktop: MacEditorState
  let width: CGFloat
  let height: CGFloat

  var body: some View {
    ZStack(alignment: .topLeading) {
      MacTheme.panelBg
      MacDesktopStripScrollOffset(model: model) {
        MacDesktopRulerTicksCanvas(model: model, height: height)
      }
      .frame(width: width, height: height, alignment: .topLeading)
      .allowsHitTesting(false)

      // Interactive Three-Point In / Out range band & draggable bracket handles (isolated scroll reader)
      MacDesktopRulerRangeOverlay(model: model, desktop: desktop, width: width, height: height)

      // Interactive timeline markers pinned along the ruler bottom edge (strip-paged Core Animation scroll)
      MacDesktopRulerMarkersOverlay(model: model, desktop: desktop, height: height)
    }
    .frame(width: width, height: height, alignment: .topLeading)
    .clipped()
    .contentShape(Rectangle())
    .gesture(
      DragGesture(minimumDistance: 0)
        .onChanged { g in
          desktop.previewingSourceClip = nil
          desktop.skimReturnTime = nil
          desktop.skimTime = nil
          model.pause()
          let rawT = max(0, min(model.cut.videoLength, model.stripTime(at: g.location.x)))
          let t: Double
          if model.snappingEnabled {
            let threshold = 8.0 / max(1.0, model.pps)
            let rangeMarks = [desktop.inPoint, desktop.outPoint].compactMap { $0 }
            var targets = model.cut.starts + [model.cut.duration] + desktop.markers.map(\.time) + rangeMarks
            targets += model.clipMarkerSnapTimes(in: model.cut)      // (the playhead catches on a clip's markers too)
            if let hit = targets.min(by: { abs($0 - rawT) < abs($1 - rawT) }), abs(hit - rawT) <= threshold {
              t = max(0, min(model.cut.videoLength, hit))
            } else {
              t = rawT
            }
          } else {
            t = rawT
          }
          model.scrub(to: t, fast: true)
        }
        .onEnded { _ in
          model.scrub(to: model.time, fast: false)
        }
    )
    .contextMenu {
      Button("Mark In Here (I)") {
        desktop.markIn(at: model.time, maxDuration: max(model.cut.duration, model.cut.videoLength))
      }
      Button("Mark Out Here (O)") {
        desktop.markOut(at: model.time, maxDuration: max(model.cut.duration, model.cut.videoLength))
      }
      if let r = desktop.effectiveRange(duration: max(model.cut.duration, model.cut.videoLength)) {
        Divider()
        Button("Play In to Out (/)") {
          model.playRange(from: r.lo, to: r.hi)
        }
        Button("Ripple Delete Range (⇧⌫)", role: .destructive) {
          if let cr = desktop.effectiveRange(duration: model.cut.duration),
             model.executeRangeDelete(from: cr.lo, to: cr.hi, forceRipple: true) {
            desktop.clearInOut()
          }
        }
        Button("Clear In and Out (⌥X)") {
          desktop.clearInOut()
        }
      }
    }
    .accessibilityLabel("Timeline ruler")
    .accessibilityIdentifier("mac.timelineRuler")
  }
}


private struct MacDesktopPlayhead: View {
  let height: CGFloat
  var frameWidth: CGFloat = 0
  var snapped: Bool = false
  let onDragStart: () -> Void
  let onDragToX: (CGFloat) -> Void
  let onDragEnd: () -> Void
  @State private var dragging = false
  @GestureState private var gestureActive = false

  private func finishDrag() {
    guard dragging else { return }
    dragging = false
    onDragEnd()
  }

  var body: some View {
    let headTint: Color = snapped ? MacTheme.accentText : MacTheme.textPrimary
    ZStack(alignment: .topLeading) {
      // Subtle 1-frame footprint highlight in the ruler to the right of the playhead when zoomed in
      if frameWidth >= 3 {
        Rectangle()
          .fill((snapped ? MacTheme.accentText : MacTheme.textPrimary).opacity(0.11))
          .frame(width: min(80, frameWidth), height: TimelineEditorModel.rulerHeight - 6)
          .offset(x: 7, y: 6)
          .allowsHitTesting(false)
      }

      ZStack(alignment: .top) {
        // Adaptive high-contrast (gold when snapped) vertical playhead needle
        Rectangle()
          .fill(headTint)
          .frame(width: snapped ? 2 : 1.5, height: max(0, height - 12))
          .offset(y: 12)
          .allowsHitTesting(false)

        // Adaptive U-shield handle cap (gold when snapped)
        PlayheadCapShape()
          .fill(snapped ? MacTheme.accent.opacity(0.28) : MacTheme.windowBg)
          .overlay(PlayheadCapShape().stroke(headTint, lineWidth: 1.5))
          .frame(width: 10, height: 12)
          .padding(.top, 5)
          .frame(width: 14, height: TimelineEditorModel.rulerHeight, alignment: .top)
          .contentShape(Rectangle())
          .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("strip"))
              .updating($gestureActive) { _, state, _ in state = true }
              .onChanged { g in
                let startedNow = !dragging
                if startedNow { dragging = true; onDragStart() }
                if startedNow && abs(g.translation.width) < 1 && abs(g.translation.height) < 1 { return }
                onDragToX(g.location.x)
              }
              .onEnded { _ in finishDrag() }
          )
          .onChange(of: gestureActive) { _, active in if !active { finishDrag() } }
          .onDisappear { finishDrag() }
      }
      .frame(width: 14, height: height, alignment: .top)
    }
    .frame(width: 14, height: height, alignment: .topLeading)
  }
}

private struct PlayheadCapShape: Shape {
  func path(in r: CGRect) -> Path {
    var p = Path()
    p.move(to: CGPoint(x: r.minX + 1.5, y: r.minY))
    p.addLine(to: CGPoint(x: r.maxX - 1.5, y: r.minY))
    p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + 1.5), control: CGPoint(x: r.maxX, y: r.minY))
    p.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * 0.62))
    p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
    p.addLine(to: CGPoint(x: r.minX, y: r.minY + r.height * 0.62))
    p.addLine(to: CGPoint(x: r.minX, y: r.minY + 1.5))
    p.addQuadCurve(to: CGPoint(x: r.minX + 1.5, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
    p.closeSubpath()
    return p
  }
}

/// Crisp NLE `[` (Mark In) and `]` (Mark Out) bracket icon for the desktop toolbar and ruler.
struct RangeBracketIcon: Shape {
  let isIn: Bool
  func path(in r: CGRect) -> Path {
    var p = Path()
    let arm = max(2.5, r.width * 0.62)
    if isIn {
      let x0 = r.minX + 1
      p.move(to: CGPoint(x: x0 + arm, y: r.minY + 0.5))
      p.addLine(to: CGPoint(x: x0, y: r.minY + 0.5))
      p.addLine(to: CGPoint(x: x0, y: r.maxY - 0.5))
      p.addLine(to: CGPoint(x: x0 + arm, y: r.maxY - 0.5))
    } else {
      let x1 = r.maxX - 1
      p.move(to: CGPoint(x: x1 - arm, y: r.minY + 0.5))
      p.addLine(to: CGPoint(x: x1, y: r.minY + 0.5))
      p.addLine(to: CGPoint(x: x1, y: r.maxY - 0.5))
      p.addLine(to: CGPoint(x: x1 - arm, y: r.maxY - 0.5))
    }
    return p
  }
}

/// Crisp U-shaped magnet icon for the Auto Snapping toolbar button (SF Symbols has no built-in "magnet").
struct MagnetIcon: Shape {
  func path(in r: CGRect) -> Path {
    var p = Path()
    let rad = r.width * 0.38
    let cx = r.midX
    let topY = r.minY + r.height * 0.12
    let arcY = r.maxY - rad - r.height * 0.08
    p.move(to: CGPoint(x: cx - rad, y: topY))
    p.addLine(to: CGPoint(x: cx - rad, y: arcY))
    p.addArc(center: CGPoint(x: cx, y: arcY), radius: rad, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
    p.addLine(to: CGPoint(x: cx + rad, y: topY))
    let tipY = topY + r.height * 0.24
    p.move(to: CGPoint(x: cx - rad - 1.5, y: tipY))
    p.addLine(to: CGPoint(x: cx - rad + 1.5, y: tipY))
    p.move(to: CGPoint(x: cx + rad - 1.5, y: tipY))
    p.addLine(to: CGPoint(x: cx + rad + 1.5, y: tipY))
    return p
  }
}

/// Vertical Preview Axis icon (vertical axis line + speaker wave) for the Hover Skimming toolbar toggle.
struct PreviewAxisIcon: Shape {
  func path(in r: CGRect) -> Path {
    var p = Path()
    let lineX = r.minX + r.width * 0.20
    p.move(to: CGPoint(x: lineX, y: r.minY + 0.5))
    p.addLine(to: CGPoint(x: lineX, y: r.maxY - 0.5))
    // Compact speaker body + sound arc to the right of the vertical axis line
    let sx = lineX + r.width * 0.22
    let midY = r.midY
    p.move(to: CGPoint(x: sx, y: midY - 1.6))
    p.addLine(to: CGPoint(x: sx + 1.6, y: midY - 1.6))
    p.addLine(to: CGPoint(x: sx + 3.6, y: midY - 3.4))
    p.addLine(to: CGPoint(x: sx + 3.6, y: midY + 3.4))
    p.addLine(to: CGPoint(x: sx + 1.6, y: midY + 1.6))
    p.addLine(to: CGPoint(x: sx, y: midY + 1.6))
    p.closeSubpath()
    p.addArc(center: CGPoint(x: sx + 3.4, y: midY), radius: 2.8, startAngle: .degrees(-48), endAngle: .degrees(48), clockwise: false)
    return p
  }
}


/// The timeline toolbar's Inline Keyframe Graph toggle, shown while what's selected can have keyframes.
private struct MacKeyframeGraphToggle: View {
  let model: TimelineEditorModel
  let action: () -> Void
  var body: some View {
    if model.desktopInlineKeyframeOwner != nil {
      let active = model.desktopInlineKeyframeLaneOpen
      Button(action: action) {
        Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(active ? MacTheme.accentText : MacTheme.textSecondary)
          .frame(width: 26, height: 24)
          .background(active ? MacTheme.toggleWell : Color.clear, in: RoundedRectangle(cornerRadius: 5))
      }
      .buttonStyle(.plain)
      .help("Inline Keyframe Graph (⌥K)")
    }
  }
}

/// The timeline toolbar's Freeze item, enabled while the selected clip has a frame at the playhead to freeze.
private struct MacFreezeMenuItem: View {
  let model: TimelineEditorModel
  let freeze: () -> Void
  var body: some View {
    Button(action: freeze) {
      Label("Freeze", systemImage: "snowflake")
    }
    .disabled(!model.canFreeze && !model.canFreezeOverlay)
  }
}

private struct MacTrackHeadersColumn: View {
  let model: TimelineEditorModel
  @Bindable var desktop: MacEditorState
  let actions: MacTimelineActions

  var body: some View {
    let rulerH = DesktopTrackLayout.rulerHeight
    VStack(spacing: 0) {
      // Ruler corner spacer (30pt, pinned above the scrollable track headers)
      Color.clear
        .frame(height: rulerH)

      // Per-row minimal Track Headers aligned pixel-for-pixel with DesktopTrackLayout
      GeometryReader { hGeo in
        let dl = DesktopTrackLayout(model: model, viewportHeight: hGeo.size.height + rulerH)
        ZStack(alignment: .topLeading) {
          // Scrolling over the track names moves the lanes up and down with them (sideways does nothing here)
          MacTimelineScrollCatcher(
            onHorizontalScroll: { _ in },
            onVerticalScroll: { dy in MacTimelineLanes.scrollLanes(model: model, by: dy, viewportHeight: hGeo.size.height + rulerH) },
            onZoom: { _, _ in }
          )
          .frame(width: hGeo.size.width, height: hGeo.size.height)

          // Upper visual rows above Main Track (each individual row gets its own Hide / Lock / Mute controls)
          ForEach(0..<dl.stickerRows, id: \.self) { r in
            rowHeader(tag: "S\(r + 1)", title: "Stickers \(r + 1)", icon: "face.smiling", kind: .sticker, row: r, width: hGeo.size.width, height: DesktopTrackLayout.compactRowStep)
              .offset(y: dl.stickerRowY(r) - rulerH)
          }
          ForEach(0..<dl.captionRows, id: \.self) { r in
            rowHeader(tag: "CC\(r + 1)", title: "Captions \(r + 1)", icon: "captions.bubble", kind: .caption, row: r, width: hGeo.size.width, height: DesktopTrackLayout.compactRowStep)
              .offset(y: dl.captionRowY(r) - rulerH)
          }
          ForEach(0..<dl.textRows, id: \.self) { r in
            rowHeader(tag: "T\(r + 1)", title: "Text \(r + 1)", icon: "textformat", kind: .text, row: r, width: hGeo.size.width, height: DesktopTrackLayout.compactRowStep, add: r == 0 ? actions.addText : nil)
              .offset(y: dl.textRowY(r) - rulerH)
          }
          ForEach(0..<dl.effectRowsTotal, id: \.self) { r in
            rowHeader(tag: "FX\(r + 1)", title: "Effects \(r + 1)", icon: "sparkles", kind: .effect, row: r, width: hGeo.size.width, height: BlockLanes.rowStep)
              .offset(y: dl.effectRowY(r) - rulerH)
          }
          ForEach(0..<dl.graphicRows, id: \.self) { r in
            rowHeader(tag: "G\(r + 1)", title: "Graphics \(r + 1)", icon: "wand.and.stars", kind: .graphic, row: r, width: hGeo.size.width, height: BlockLanes.rowStep)
              .offset(y: dl.graphicRowY(r) - rulerH)
          }
          ForEach(0..<dl.filterRows, id: \.self) { r in
            rowHeader(tag: "FL\(r + 1)", title: "Filters \(r + 1)", icon: "camera.filters", kind: .filter, row: r, width: hGeo.size.width, height: BlockLanes.rowStep)
              .offset(y: dl.filterRowY(r) - rulerH)
          }
          ForEach(0..<dl.overlayRows, id: \.self) { r in
            rowHeader(tag: "V\(r + 2)", title: "Overlay \(r + 1)", icon: "square.on.square", kind: .overlay, row: r, width: hGeo.size.width, height: dl.overlayRowStep(for: r), showsMute: true, showsViewMenu: true)
              .contextMenu { trackViewMenuContent(target: .overlay(r)) }
              .offset(y: dl.overlayRowY(r) - rulerH)
          }

          // Main Video Track header (band matching dl.mainBandTop ..< dl.clipsBottom)
          mainTrackHeader(width: hGeo.size.width, bandHeight: dl.mainBandHeight)
            .offset(y: dl.mainBandTop - rulerH)

          // Inline Keyframe Curve Lane header directly under Main Track when expanded
          if dl.inlineKeyframeH > 0 {
            MacInlineKeyframeHeader(model: model)
              .frame(width: hGeo.size.width)
              .offset(y: dl.inlineKeyframeY - rulerH)
          }

          // Lower audio rows below Main Track
          ForEach(0..<dl.audioRows, id: \.self) { r in
            rowHeader(tag: "A\(r + 1)", title: "Audio \(r + 1)", icon: "music.note", kind: .audio, row: r, width: hGeo.size.width, height: dl.audioRowStep, add: r == 0 ? actions.addAudio : nil, showsMute: true, showsViewMenu: true)
              .contextMenu { trackViewMenuContent(target: .audio(r)) }
              .offset(y: dl.audioRowY(r) - rulerH)
          }
        }
        .frame(width: hGeo.size.width, height: hGeo.size.height, alignment: .topLeading)
      }
      .clipped()
    }
    .background(MacTheme.panelBg)
  }

  private enum TrackViewTarget {
    case main
    case overlay(Int)
    case audio(Int)
  }

  private func mainTrackHeader(width: CGFloat, bandHeight: CGFloat) -> some View {
    let coverH = min(44, max(20, bandHeight - 6))
    return HStack(spacing: 3) {
      Text("V1")
        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
        .foregroundStyle(MacTheme.textSecondary)
        .frame(width: 16, alignment: .leading)

      HStack(spacing: 1) {
        headerIcon(desktop.lockedLanes.contains(.main) ? "lock.fill" : "lock.open",
                   active: desktop.lockedLanes.contains(.main),
                   help: desktop.lockedLanes.contains(.main) ? "Unlock Main Track" : "Lock Main Track") {
          desktop.toggleLock(.main)
          model.lockedLanes = desktop.lockedLanes
          model.show(desktop.lockedLanes.contains(.main) ? "Track locked" : "Track unlocked", for: 1.1)
        }
        headerIcon(desktop.hiddenLanes.contains(.main) ? "eye.slash" : "eye",
                   active: desktop.hiddenLanes.contains(.main),
                   help: desktop.hiddenLanes.contains(.main) ? "Show Main Track" : "Hide Main Track") {
          desktop.toggleHide(.main)
          model.hiddenLanes = desktop.hiddenLanes
        }
        headerIcon(model.laneShape.muteClips ? "speaker.slash.fill" : "speaker.wave.2",
                   active: model.laneShape.muteClips,
                   help: model.laneShape.muteClips ? "Unmute Main Audio" : "Mute Main Audio",
                   id: "timeline.muteClips") {
          model.toggleMuteClips()
        }
        trackEllipsisMenu(target: .main, id: "mac.trackHeader.viewSettings")
      }

      Spacer(minLength: 2)

      // Compact Cover button tile right beside clip 0
      Button(action: actions.openCover) {
        ZStack {
          RoundedRectangle(cornerRadius: 4).fill(MacTheme.controlBg)
          if let cover = model.coverPicture {
            Image(uiImage: cover).resizable().scaledToFill()
              .overlay(Color.black.opacity(0.62))
          }
          VStack(spacing: 1.5) {
            Image(systemName: "pencil").font(.system(size: 9, weight: .medium))
            if coverH >= 36 {
              Text("Cover").font(.system(size: 8.5, weight: .medium))
            }
          }
          .foregroundStyle(MacTheme.textSecondary)
        }
        .frame(width: 36, height: coverH)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
      }
      .buttonStyle(.plain)
      .disabled(model.laneShape.noPieces)
      .opacity(model.laneShape.noPieces ? 0.35 : 1)
      .help("Edit Video Cover")
    }
    .padding(.horizontal, 6)
    .frame(width: width, height: bandHeight)
    .background(Color.white.opacity(0.022))
    .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }
    .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1) }
    .contextMenu { trackViewMenuContent(target: .main) }
  }

  private func trackEllipsisMenu(target: TrackViewTarget, id: String? = nil) -> some View {
    Menu {
      trackViewMenuContent(target: target)
    } label: {
      Image(systemName: "ellipsis")
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(MacTheme.textSecondary)
        .frame(width: 19, height: 20)
        .contentShape(Rectangle())
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .frame(width: 19, height: 20)
    .help("Track height & Audio waveform size")
    .accessibilityLabel("Track view settings")
    .accessibilityIdentifier(id ?? "")
  }

  @ViewBuilder private func trackViewMenuContent(target: TrackViewTarget) -> some View {
    let currentHeight: MacTrackHeight = {
      switch target {
      case .main: return desktop.trackHeight
      case .overlay(let r): return desktop.trackHeight(forOverlayRow: r)
      case .audio: return desktop.audioTrackHeight
      }
    }()
    let currentWave: MacWaveformSize = {
      switch target {
      case .main: return desktop.waveformSize
      case .overlay(let r): return desktop.waveformSize(forOverlayRow: r)
      case .audio: return desktop.waveformSize
      }
    }()
    Menu("Track height") {
      ForEach(MacTrackHeight.allCases) { th in
        Button {
          switch target {
          case .main:
            desktop.trackHeight = th
            model.desktopTrackHeight = th
          case .overlay(let r):
            desktop.overlayTrackHeights[r] = th
            model.desktopOverlayTrackHeights[r] = th
          case .audio:
            desktop.audioTrackHeight = th
            model.desktopAudioTrackHeight = th
          }
          model.show("Track height: \(th.rawValue)", for: 1.2)
        } label: {
          if currentHeight == th {
            Label(th.rawValue, systemImage: "checkmark")
          } else {
            Text(th.rawValue)
          }
        }
      }
    }
    if case .audio = target {
      // Standalone audio tracks show full-height waveforms that scale with Track height.
    } else {
      Menu("Audio waveform size") {
        ForEach(MacWaveformSize.allCases) { sz in
          Button {
            switch target {
            case .main:
              desktop.waveformSize = sz
              model.desktopWaveformSize = sz
              model.desktopWaveformHeight = sz.stripHeight
            case .overlay(let r):
              desktop.overlayWaveformSizes[r] = sz
              model.desktopOverlayWaveformSizes[r] = sz
            case .audio:
              break
            }
            model.show("Waveform: \(sz.rawValue)", for: 1.2)
          } label: {
            if currentWave == sz {
              Label(sz.rawValue, systemImage: "checkmark")
            } else {
              Text(sz.rawValue)
            }
          }
        }
      }
    }
  }

  private func rowHeader(tag: String, title: String, icon: String, kind: MacTrackRowKind, row: Int, width: CGFloat, height: CGFloat, add: (() -> Void)? = nil, showsMute: Bool = false, showsViewMenu: Bool = false) -> some View {
    let locked = model.isRowLocked(kind, row: row)
    let hidden = model.isRowHidden(kind, row: row)
    let muted = kind == .overlay ? model.isOverlayRowMuted(row) : (kind == .audio ? model.isAudioRowMuted(row) : false)
    return HStack(spacing: 2) {
      HStack(spacing: 3) {
        if !showsViewMenu {
          Image(systemName: icon)
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(locked ? MacTheme.accentText : MacTheme.textMuted)
            .frame(width: 12)
        }
        Text(tag)
          .font(.system(size: 9, weight: .semibold).monospacedDigit())
          .foregroundStyle(MacTheme.textMuted)
          .fixedSize()
      }
      Spacer(minLength: 0)
      if let add {
        let addName = kind == .text ? "Text" : (kind == .audio ? "Audio" : title)
        headerIcon("plus", active: false, help: "Add \(addName)", action: add)
      }
      if showsViewMenu {
        headerIcon(locked ? "lock.fill" : "lock.open",
                   active: locked,
                   help: locked ? "Unlock \(title)" : "Lock \(title)") {
          desktop.toggleLockRow(kind, row: row)
          model.lockedRows = desktop.lockedRows
          model.show(model.isRowLocked(kind, row: row) ? "Track locked" : "Track unlocked", for: 1.1)
        }
      }
      if kind != .audio {
        headerIcon(hidden ? "eye.slash" : "eye",
                   active: hidden,
                   help: hidden ? "Show \(title)" : "Hide \(title)") {
          desktop.toggleHideRow(kind, row: row)
          model.hiddenRows = desktop.hiddenRows
        }
      }
      if showsMute {
        headerIcon(muted ? "speaker.slash.fill" : "speaker.wave.2",
                   active: muted,
                   help: muted ? "Unmute \(title)" : "Mute \(title)") {
          if kind == .overlay { model.toggleMuteOverlayRow(row) }
          else if kind == .audio { model.toggleMuteAudioRow(row) }
        }
      }
      if showsViewMenu {
        trackEllipsisMenu(target: kind == .audio ? .audio(row) : .overlay(row), id: "mac.trackHeader.\(kind == .audio ? "audio" : "overlay")ViewSettings.\(row)")
      } else {
        headerIcon(locked ? "lock.fill" : "lock.open",
                   active: locked,
                   help: locked ? "Unlock \(title)" : "Lock \(title)") {
          desktop.toggleLockRow(kind, row: row)
          model.lockedRows = desktop.lockedRows
          model.show(model.isRowLocked(kind, row: row) ? "Track locked" : "Track unlocked", for: 1.1)
        }
      }
    }
    .padding(.horizontal, 6)
    .frame(width: width, height: max(24, height))
  }

  private func headerIcon(_ symbol: String, active: Bool, help: String, id: String? = nil, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 10.5, weight: .regular))
        .foregroundStyle(active ? MacTheme.accentText : MacTheme.textMuted)
        .frame(width: 19, height: 20)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(help)
    .accessibilityIdentifier(id ?? "")
  }
}

// MARK: - Live Stereo VU Audio Level Meter (with Peak-Hold dB Readout & Scale Ticks)

struct MacAudioMeterColumn: View {
  let model: TimelineEditorModel
  @State private var smoothL: Double = 0
  @State private var smoothR: Double = 0
  @State private var peakL: Double = 0
  @State private var peakR: Double = 0
  @State private var maxPeakDb: Double = -60
  @State private var clipped = false

  static let minMeterDb: Double = -60.0
  static let maxMeterDb: Double = 6.0

  /// Converts linear amplitude (`0...2.0`) to decibels relative to full scale (`-60...+6 dB`).
  static func peakDecibels(amplitude: Double) -> Double {
    guard amplitude > 0.001 else { return minMeterDb }
    return min(maxMeterDb, max(minMeterDb, 20.0 * log10(amplitude)))
  }

  /// Single shared dB-to-normalized-height mapping (`-60 dB` → `0.0`, `0 dB` → `60/66`, `+6 dB` → `1.0`)
  /// used for BOTH printed scale ticks and bar heights so every tick aligns exactly with the meter bar.
  static func normalizedPosition(decibels db: Double) -> Double {
    min(1.0, max(0.0, (db - minMeterDb) / (maxMeterDb - minMeterDb)))
  }

  /// Maps linear amplitude (`0...2.0`) to normalized meter height (`0...1`) aligned with the printed `-60...+6 dB` scale.
  static func meterFill(amplitude: Double) -> Double {
    guard amplitude > 0.001 else { return 0 }
    return normalizedPosition(decibels: peakDecibels(amplitude: amplitude))
  }

  private var peakReadoutText: String {
    guard maxPeakDb > -59.5 else { return "−∞" }
    if maxPeakDb >= -0.05 { return String(format: "+%.0f", max(0, maxPeakDb)) }
    return String(format: "%.0f", maxPeakDb)
  }

  private var peakReadoutColor: Color {
    if clipped || maxPeakDb >= -0.5 {
      return Color(UIColor { $0.userInterfaceStyle == .light
        ? UIColor(red: 0.72, green: 0.11, blue: 0.11, alpha: 1)
        : UIColor(red: 0.98, green: 0.36, blue: 0.36, alpha: 1) })
    }
    if maxPeakDb >= -6.0 {
      return Color(UIColor { $0.userInterfaceStyle == .light
        ? UIColor(red: 0.56, green: 0.35, blue: 0.0, alpha: 1)
        : UIColor(red: 0.96, green: 0.78, blue: 0.22, alpha: 1) })
    }
    return maxPeakDb > -59.5 ? MacTheme.accentText : MacTheme.textSecondary
  }

  var body: some View {
    let meterActive = model.playing || smoothL > 0.002 || smoothR > 0.002 || peakL > 0.02 || peakR > 0.02
    TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !meterActive)) { ctx in
      VStack(spacing: 3) {
        // Clickable Peak-Hold dB readout badge (click to reset peak hold & clip indicator)
        Button {
          maxPeakDb = -60
          clipped = false
        } label: {
          Text(peakReadoutText)
            .font(.system(size: 8.5, weight: .bold).monospacedDigit())
            .foregroundStyle(clipped ? .white : peakReadoutColor)
            .frame(maxWidth: .infinity)
            .frame(height: 15)
            .background(
              clipped ? Color(red: 0.85, green: 0.18, blue: 0.18) : MacTheme.windowBg,
              in: RoundedRectangle(cornerRadius: 3)
            )
            .padding(.horizontal, 3)
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
        .help("Peak dB (click to reset)")

        GeometryReader { geo in
          HStack(spacing: 2) {
            // dB scale ticks (6, 0, -6, -12, -20, -30, -50) aligned pixel-for-pixel with meterFill(amplitude:)
            ZStack(alignment: .topTrailing) {
              ForEach([6, 0, -6, -12, -20, -30, -50], id: \.self) { tick in
                let frac = CGFloat(Self.normalizedPosition(decibels: Double(tick)))
                let y = max(0, min(geo.size.height - 9, (1.0 - frac) * geo.size.height - 4))
                let tickColor: Color = tick >= 0
                  ? Color(UIColor { $0.userInterfaceStyle == .light
                      ? UIColor(red: 0.72, green: 0.11, blue: 0.11, alpha: 1)
                      : UIColor(red: 0.98, green: 0.38, blue: 0.38, alpha: 1) })
                  : MacTheme.textSecondary
                Text("\(tick)")
                  .font(.system(size: 6.5, weight: .medium).monospacedDigit())
                  .foregroundStyle(tickColor)
                  .offset(y: y)
              }
            }
            .frame(width: 15, height: geo.size.height, alignment: .topTrailing)

            HStack(spacing: 2) {
              meterBar(fill: smoothL, peak: peakL, height: geo.size.height)
              meterBar(fill: smoothR, peak: peakR, height: geo.size.height)
            }
          }
          .padding(.horizontal, 3)
        }
        HStack(spacing: 2) {
          Color.clear.frame(width: 15, height: 10)
          Text("L")
            .font(.system(size: 7.5, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(maxWidth: .infinity)
          Text("R")
            .font(.system(size: 7.5, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 3)
        .padding(.bottom, 4)
      }
      .onChange(of: ctx.date) { _, _ in
        let levels = model.audioMeterLevels()
        let nextL = Self.meterFill(amplitude: levels.left)
        let nextR = Self.meterFill(amplitude: levels.right)
        let instantDb = Self.peakDecibels(amplitude: max(levels.left, levels.right))
        if instantDb > maxPeakDb {
          maxPeakDb = instantDb
        } else if !model.playing && maxPeakDb > -60 && !clipped {
          maxPeakDb = max(-60, maxPeakDb - 0.6)
        }
        if instantDb >= -0.2 { clipped = true }
        smoothL = nextL > smoothL ? nextL : (smoothL * 0.72 + nextL * 0.28)
        smoothR = nextR > smoothR ? nextR : (smoothR * 0.72 + nextR * 0.28)
        if smoothL < 0.002 && nextL == 0 { smoothL = 0 }
        if smoothR < 0.002 && nextR == 0 { smoothR = 0 }
        peakL = max(smoothL, max(0, peakL - 0.015))
        peakR = max(smoothR, max(0, peakR - 0.015))
      }
    }
    .background(MacTheme.panelBg)
    .accessibilityLabel("Audio level meter")
    .accessibilityIdentifier("mac.audioMeter")
  }

  private func meterBar(fill: Double, peak: Double, height: CGFloat) -> some View {
    ZStack(alignment: .bottom) {
      RoundedRectangle(cornerRadius: 2).fill(MacTheme.windowBg)
      LinearGradient(
        stops: [
          .init(color: MacTheme.accent, location: 0.0),
          .init(color: MacTheme.accent, location: CGFloat(Self.normalizedPosition(decibels: -12))),
          .init(color: Color(red: 0.96, green: 0.78, blue: 0.22), location: CGFloat(Self.normalizedPosition(decibels: -6))),
          .init(color: Color(red: 0.95, green: 0.24, blue: 0.24), location: CGFloat(Self.normalizedPosition(decibels: 0))),
          .init(color: Color(red: 0.95, green: 0.24, blue: 0.24), location: 1.0),
        ],
        startPoint: .bottom,
        endPoint: .top
      )
      .clipShape(RoundedRectangle(cornerRadius: 2))
      .mask(alignment: .bottom) {
        Rectangle().frame(height: max(0, height * CGFloat(fill)))
      }
      if peak > 0.02 {
        Rectangle()
          .fill(peak >= Self.normalizedPosition(decibels: 0) ? Color.red : .white.opacity(0.9))
          .frame(height: 1.5)
          .offset(y: -max(0, height * CGFloat(peak) - 1.5))
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

// MARK: - Catalyst Scroll/Zoom & Hover Gesture Catchers

/// Desktop timeline scroll & ⌘+wheel zoom catcher (passes pointer X for cursor-anchored zoom).
///
/// Its scroll recognizer sits on the window, not on this view: the view is behind the lanes, and over a clip, a text or
/// any other block the window's hit-test lands on the SwiftUI host instead, so a recognizer on the view only heard
/// scrolls over empty space — a busy timeline couldn't be scrolled up and down. It takes a scroll that starts over this
/// view's frame, in this view's own screen (not under a sheet or popover, nor over a scroll view or text view of its
/// own, such as Edit Pilot's chat), as `MacFinderDropWindowRouter` does for Finder drops.
struct MacTimelineScrollCatcher: UIViewRepresentable {
  let onHorizontalScroll: (CGFloat) -> Void
  let onVerticalScroll: (CGFloat) -> Void
  let onZoom: (CGFloat, CGFloat) -> Void

  func makeUIView(context: Context) -> ScrollCatcherView {
    let v = ScrollCatcherView()
    v.onHorizontalScroll = onHorizontalScroll
    v.onVerticalScroll = onVerticalScroll
    v.onZoom = onZoom
    return v
  }

  func updateUIView(_ v: ScrollCatcherView, context: Context) {
    v.onHorizontalScroll = onHorizontalScroll
    v.onVerticalScroll = onVerticalScroll
    v.onZoom = onZoom
  }

  static func dismantleUIView(_ v: ScrollCatcherView, coordinator: ()) {
    v.tearDown()
  }

  final class ScrollCatcherView: UIView, UIGestureRecognizerDelegate {
    var onHorizontalScroll: ((CGFloat) -> Void)?
    var onVerticalScroll: ((CGFloat) -> Void)?
    var onZoom: ((CGFloat, CGFloat) -> Void)?
    private var lastTranslation: CGPoint = .zero
    private let pan = UIPanGestureRecognizer()

    override init(frame: CGRect) {
      super.init(frame: frame)
      backgroundColor = .clear
      isUserInteractionEnabled = false
      pan.addTarget(self, action: #selector(handleScroll(_:)))
      pan.allowedScrollTypesMask = .all
      pan.maximumNumberOfTouches = 0          // scrolls only (a trackpad's two fingers, a mouse wheel), never a click-drag
      pan.cancelsTouchesInView = false
      pan.delaysTouchesBegan = false
      pan.delaysTouchesEnded = false
      pan.delegate = self
    }

    required init?(coder: NSCoder) { fatalError() }

    func tearDown() {
      pan.view?.removeGestureRecognizer(pan)
      pan.delegate = nil
      onHorizontalScroll = nil
      onVerticalScroll = nil
      onZoom = nil
    }

    override func willMove(toWindow newWindow: UIWindow?) {
      super.willMove(toWindow: newWindow)
      if newWindow == nil {
        pan.view?.removeGestureRecognizer(pan)
      }
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      if pan.view !== window {
        pan.view?.removeGestureRecognizer(pan)
        window?.addGestureRecognizer(pan)
      }
    }

    /// A scroll is this timeline's when it starts over this view, the view is showing, and what the pointer is over
    /// belongs to the same screen and isn't something that scrolls or takes text itself.
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
      guard g === pan, let window, !isHidden, alpha > 0.01 else { return true }
      let local = g.location(in: self)
      guard bounds.contains(local) else { return false }
      guard let hit = window.hitTest(g.location(in: window), with: nil) else { return false }
      if hit === self || isDescendant(of: hit) { return true }
      guard let root = Self.screenRoot(of: self), hit.isDescendant(of: root) else { return false }
      var v: UIView? = hit
      while let cur = v, cur !== root {
        if cur is UIScrollView || cur is UITextView || cur is UITextField { return false }
        v = cur.superview
      }
      return true
    }

    /// The view of the nearest view controller above `view` (its screen: a sheet or popover is another one).
    private static func screenRoot(of view: UIView) -> UIView? {
      var v: UIView? = view
      while let cur = v {
        if cur.next is UIViewController { return cur }
        v = cur.superview
      }
      return nil
    }

    @objc private func handleScroll(_ g: UIPanGestureRecognizer) {
      let t = g.translation(in: self)
      var dx = g.state == .began ? t.x : t.x - lastTranslation.x
      var dy = g.state == .began ? t.y : t.y - lastTranslation.y
      lastTranslation = (g.state == .ended || g.state == .cancelled) ? .zero : t
      let mods = g.modifierFlags
      if mods.contains(.command) || mods.contains(.alternate) {
        let locX = g.location(in: self).x
        if abs(dy) > 0.1 { onZoom?(dy, locX) }
        return
      }
      // ⇧ + wheel pans the timeline sideways, as in every desktop editor (a mouse wheel only ever scrolls up and down)
      if mods.contains(.shift), abs(dy) > abs(dx) {
        dx = dy
        dy = 0
      }
      if abs(dx) >= abs(dy) {
        if abs(dx) > 0.1 { onHorizontalScroll?(dx) }
      } else {
        if abs(dy) > 0.1 { onVerticalScroll?(dy) }
      }
    }

    func gestureRecognizer(_ a: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith b: UIGestureRecognizer) -> Bool { true }
  }
}

/// 45° diagonal hatch stripes drawn across the full width of every locked timeline row/lane (clipped strictly below the ruler).
private struct MacLockedTrackHatchOverlay: View {
  let model: TimelineEditorModel
  let layout: DesktopTrackLayout
  let width: CGFloat
  let height: CGFloat

  private var lockedBands: [(y: CGFloat, h: CGFloat)] {
    var bands: [(CGFloat, CGFloat)] = []
    if model.isRowLocked(.main, row: 0) {
      bands.append((layout.mainBandTop, layout.mainBandHeight))
    }
    for r in 0..<layout.overlayRows where model.isRowLocked(.overlay, row: r) {
      bands.append((layout.overlayRowY(r), layout.overlayBlockHeight(for: r)))
    }
    for r in 0..<layout.filterRows where model.isRowLocked(.filter, row: r) {
      bands.append((layout.filterRowY(r), DesktopTrackLayout.compactBlockHeight))
    }
    for r in 0..<layout.graphicRows where model.isRowLocked(.graphic, row: r) {
      bands.append((layout.graphicRowY(r), DesktopTrackLayout.compactBlockHeight))
    }
    for r in 0..<layout.effectRowsTotal where model.isRowLocked(.effect, row: r) {
      bands.append((layout.effectRowY(r), DesktopTrackLayout.compactBlockHeight))
    }
    for r in 0..<layout.textRows where model.isRowLocked(.text, row: r) {
      bands.append((layout.textRowY(r), DesktopTrackLayout.compactBlockHeight))
    }
    for r in 0..<layout.captionRows where model.isRowLocked(.caption, row: r) {
      bands.append((layout.captionRowY(r), DesktopTrackLayout.compactBlockHeight))
    }
    for r in 0..<layout.stickerRows where model.isRowLocked(.sticker, row: r) {
      bands.append((layout.stickerRowY(r), DesktopTrackLayout.compactBlockHeight))
    }
    for r in 0..<layout.audioRows where model.isRowLocked(.audio, row: r) {
      bands.append((layout.audioRowY(r), layout.audioBlockHeight))
    }
    return bands
  }

  var body: some View {
    let bands = lockedBands
    if !bands.isEmpty {
      Canvas { ctx, size in
        let rulerH = DesktopTrackLayout.rulerHeight
        let clipRect = CGRect(x: 0, y: rulerH, width: size.width, height: max(0, size.height - rulerH))
        ctx.clip(to: Path(clipRect))
        let spacing: CGFloat = 9
        for band in bands {
          let r = CGRect(x: 0, y: band.y, width: size.width, height: band.h)
          guard r.maxY > rulerH && r.minY < size.height else { continue }
          ctx.fill(Path(r), with: .color(Color.black.opacity(0.16)))
          var stripes = Path()
          var x = -band.h
          while x < size.width + band.h {
            stripes.move(to: CGPoint(x: x, y: r.maxY))
            stripes.addLine(to: CGPoint(x: x + band.h, y: r.minY))
            x += spacing
          }
          ctx.drawLayer { layer in
            layer.clip(to: Path(r))
            layer.stroke(stripes, with: .color(Color.white.opacity(0.16)), lineWidth: 1.4)
          }
        }
      }
      .frame(width: width, height: height)
    }
  }
}
