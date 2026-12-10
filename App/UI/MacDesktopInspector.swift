// Right Contextual Inspector Card for the Mac desktop editor:
// - 46pt #303030 top tab bar flush with Browser & Player headers (#56BECA active text + underline)
// - Inline desktop inspectors for every kind of selection:
//   * Main Video/Photo Clip & Clip Overlay: Video (Basic + Blend + Motion Blur | Remove BG | Mask | Canvas),
//     Audio (Basic | Voice Changer), Speed (Standard + Smooth Slow-Mo | Curve), Animation (In | Out | Combo +
//     Duration), Adjustment (All 15 Adjust.tools | Filter + Strength | HSL/Curves)
//   * Filter Block & Adjustment Block on Timeline: live Strength / all 15 Adjust sliders + switcher + footer
//   * Video Effect Block on Timeline: live EffectSettings sliders + Object selector + footer
//   * Transition on Cut: live Duration slider + quick switcher + Apply to all / Remove footer
//   * Audio Track: Basic (Volume, Fade in/out, Noise, Enhance, Remove voice) | Voice Changer | Speed
//   * Text / Caption / Sticker: live inline text editor, Font, Size, Alignment, Color + Style
import SwiftUI
import UniformTypeIdentifiers
import VideoAgentCore

/// Actions wired from TimelineEditor so the Inspector can launch every existing VidAgent tool cleanly.
struct MacInspectorActions {
  let openPanel: (TimelineEditor.Panel) -> Void
  let openAdjustTab: (TimelineEditor.AdjustTab) -> Void
  let openSpeedTab: (TimelineEditor.SpeedTab) -> Void
  let openRemoveBGTab: (TimelineEditor.RemoveBGTab) -> Void
  var pickCutoutBackgroundImage: () -> Void = {}
  let openCrop: () -> Void
  let openReplace: () -> Void
  let openFreeze: () -> Void
  let openReverse: () -> Void
  let openTextStyle: () -> Void
  let openTextBasic: () -> Void
  let openCaptionStyle: () -> Void
  let openCaptionList: () -> Void
  let openStickerAnimations: () -> Void
  let openLayers: () -> Void
  let openRatio: () -> Void
  let openBackground: () -> Void
  let openCover: () -> Void
  let openTranscript: () -> Void
  let openExportSettings: () -> Void
  let openProjectSettings: () -> Void
  let backupProject: () -> Void
  let openClipEffects: () -> Void
  let openBeats: () -> Void
  let openReframe: () -> Void
  let eyedrop: (@escaping (String) -> Void) -> Void
  let importSubtitles: () -> Void
  let exportSubtitles: () -> Void
  let importLook: () -> Void
  /// Color match's reference picker (a frame of the video or an image), whose Apply matches the selection to it.
  let chooseColorMatch: () -> Void
  let closeActivePanel: () -> Void
}

/// The Mac inspector's Position row for a speech caption, in the desktop's units like every other Position row there
/// (PositionUnits.desktopShown: two units to a project pixel, X counting right and Y counting up from the frame's
/// middle).
enum MacCaptionPosition {
  /// What the row shows for a caption whose box is at `boxX`, `boxY` (px of the frame, its top leading corner).
  static func shown(boxX: Double, boxY: Double, boxW: Double, boxH: Double, frameW: Double, frameH: Double) -> (x: Double, y: Double) {
    (PositionUnits.desktopShown(boxX + boxW / 2 - frameW / 2, y: false),
     PositionUnits.desktopShown(boxY + boxH / 2 - frameH / 2, y: true))
  }
  /// Where the caption's middle goes (px of the frame, from its top leading corner) for `units` typed in the row.
  static func middle(_ units: Double, y: Bool, frameW: Double, frameH: Double) -> Double {
    (y ? frameH : frameW) / 2 + PositionUnits.desktopPixels(units, y: y)
  }
}

/// The inspector's LUT Strength row: what its slider shows, and its two ends. The row is drawn with one strength and
/// can be let go before it is drawn again (a typed number commits at once), so the commit writes the strength as the
/// cut has it now, not the one the row was drawn with (which put a typed strength back to the old number).
struct MacLUTStrengthRow {
  /// The strength the row was drawn with: what the slider and the percent show.
  let drawn: Double
  /// The strength as the cut has it now.
  let live: () -> Double
  /// Writes a strength: `true` while the row is being changed, `false` for the commit that ends the undo step.
  let write: (Double, Bool) -> Void
  /// A dragged or typed value, while the row is being changed.
  func change(_ v: Double) { write(v, true) }
  /// The row let go: the step ends on the cut's own strength.
  func commit() { write(live(), false) }
}

struct MacDesktopInspector<ActivePanel: View>: View {
  let model: TimelineEditorModel
  @Bindable var desktop: MacEditorState
  let hasActivePanel: Bool
  let activePanelTitle: String
  let actions: MacInspectorActions
  @ViewBuilder let activePanelContent: () -> ActivePanel

  @FocusState private var effectFieldFocused: Bool
  @FocusState private var inlineTextFocused: Bool
  @FocusState private var compoundNameFocused: Bool
  @FocusState private var captionLineFocused: Bool
  @FocusState private var ownEffectFieldFocused: Bool
  @State private var inlineTextDraft = ""
  @State private var inlineTextSelection: TextSelection?
  @State private var cutoutStrokeDrag: (slider: CutoutOutline.Slider, id: Int)?
  @State private var ownEffectJoinID = Int.random(in: 1...Int.max)
  @State private var beatDensityDrag: Double?
  @State private var velocityFreqDrag: Double?
  @State private var velocitySpeedDrag: Double?
  @State private var velocityIntensityDrag: Double?
  @State private var compoundNameDraft = ""
  @State private var compoundDraftTarget: (id: UUID, name: String)?
  @State private var captionTextDraft = ""
  @State private var captionDraftItem: TimelineEditorModel.DesktopCaptionItem?
  @State private var captionStylePart = "Text"
  @State private var captionFilter = "All"
  @State private var captionAnimTab = "In"
  @State private var fadeDragIn: Double?
  @State private var fadeDragOut: Double?
  @State private var captionSizeDrag: Double?
  @State private var captionRotationDrag: Double?
  @State private var captionOpacityDrag: Double?
  @State private var captionLookDrag: (key: String, value: Double)?
  @State private var addingCaptionFont = false
  @State private var captionFontError: String?
  @State private var captionAccentSheet = false
  @State private var savedPresets = AdjustPresets.shared
  @State private var savePresetDraft: (values: [String: Double], maps: [String: [String: [Double]]])?
  @State private var savePresetName = ""
  @State private var renamingPreset: AdjustPresets.Preset?
  @State private var renamePresetName = ""
  @State private var normalizingLoudness = false
  /// Whether the edit shows HDR footage (asked when Details shows, and again when its clips change).
  @State private var detailsHDRFootage = false
  @State private var favorites = MacDesktopFavorites.shared
  @State private var animFavoritesOnly = false
  @State private var captionFindOpen = false
  @State private var captionFindQuery = ""
  @State private var captionReplaceText = ""
  @State private var holdingGradeCompare = false
  /// The LUT box ticked with no look chosen yet, for this item (inlineLUTSection's armKey): kept here, not in the edit.
  @State private var lutArmed: String?
  @State private var showFontBrowser = false
  @State private var showCaptionFontBrowser = false
  @State private var collapsedSections: Set<String> = []
  @State private var resyncingCaptions = false
  @State private var overlayTransitionDragBase: TimelineCut?
  @State private var analysisClip: ImportedClip?
  @AppStorage(TimelineEditorModel.snapToBeatsKey) private var snapToBeats = true

  private var inspectorSelectionKey: String {
    if hasActivePanel { return "panel:\(activePanelTitle)" }
    if let c = model.transitionCut { return "trans:\(c)" }
    if let o = model.selectedOverlayTransition { return "ovtrans:\(o)" }
    if let cid = model.selectedCompoundID { return "comp:\(cid.uuidString)" }
    if let b = model.selectedBlock { return "block:\(String(describing: b))" }
    if let i = model.selected, model.cut.pieces.indices.contains(i) {
      return "piece:\(model.cut.pieces[i].token.id.uuidString)"
    }
    if let lead = model.marqueePieces.sorted().first(where: { model.cut.pieces.indices.contains($0) && !model.cut.pieces[$0].isGap }) {
      return "mpiece:\(model.cut.pieces[lead].token.id.uuidString)"
    }
    if let j = model.selectedClipOverlay, model.cut.clipOverlays.indices.contains(j) {
      return "ov:\(model.cut.clipOverlays[j].tag.value)"
    }
    if let leadOv = model.marqueeClipOverlays.sorted().first(where: { model.cut.clipOverlays.indices.contains($0) && !model.cut.clipOverlays[$0].photo })
        ?? model.marqueeClipOverlays.sorted().first(where: { model.cut.clipOverlays.indices.contains($0) }) {
      return "mov:\(model.cut.clipOverlays[leadOv].tag.value)"
    }
    if let j = model.selectedTrack, model.cut.tracks.indices.contains(j) {
      return "tr:\(model.cut.tracks[j].token.id.uuidString)"
    }
    if let leadTr = model.marqueeTracks.sorted().first(where: { model.cut.tracks.indices.contains($0) }) {
      return "mtr:\(model.cut.tracks[leadTr].token.id.uuidString)"
    }
    if let j = model.selectedText, model.cut.texts.indices.contains(j) {
      return "tx:\(model.cut.texts[j].token.id.uuidString)"
    }
    if let line = model.selectedLine { return "cap:\(line.key)" }
    if let lead = model.captionLines.first(where: { model.multiCaptions.contains($0.key) }) {
      return "mcap:\(lead.key)"
    }
    if let j = model.selectedOverlay, model.cut.overlays.indices.contains(j) {
      return "st:\(model.cut.overlays[j].token.id.uuidString)"
    }
    return "project"
  }

  var body: some View {
    VStack(spacing: 0) {
      if hasActivePanel {
        activePanelHeader
        Rectangle().fill(MacTheme.hairline).frame(height: 1)
        activePanelContent()
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(MacTheme.panelBg)
      } else if let cutIdx = model.transitionCut, model.cut.pieces.indices.contains(cutIdx) {
        transitionInspector(cutIndex: cutIdx)
      } else if let ovIdx = model.selectedOverlayTransition,
                model.cut.clipOverlays.indices.contains(ovIdx),
                model.cut.clipOverlayJoin(into: ovIdx) != nil {
        overlayTransitionInspector(into: ovIdx)
      } else if let cid = model.selectedCompoundID,
                let comp = model.compounds.first(where: { $0.id == cid }) {
        compoundInspector(compound: comp)
      } else if let j = model.selectedEffectIndex, model.cut.creatorEffects.indices.contains(j) {
        effectBlockInspector(index: j, block: model.cut.creatorEffects[j])
      } else if let j = model.selectedFilterIndex, model.cut.filterBlocks.indices.contains(j) {
        filterBlockInspector(index: j, block: model.cut.filterBlocks[j])
      } else if let j = model.selectedGraphicIndex, model.cut.graphicClips.indices.contains(j) {
        graphicClipInspector(index: j, clip: model.cut.graphicClips[j])
      } else if let i = model.selected, model.cut.pieces.indices.contains(i) {
        if model.cut.pieces[i].isGap {
          gapInspector(index: i, piece: model.cut.pieces[i])
        } else {
          let batchCount = model.marqueePieces.contains(i) ? max(1, model.marqueePieces.count) : 1
          clipInspector(index: i, piece: model.cut.pieces[i], batchCount: batchCount)
        }
      } else if let leadIdx = model.marqueePieces.sorted().first(where: { model.cut.pieces.indices.contains($0) && !model.cut.pieces[$0].isGap }) {
        clipInspector(index: leadIdx, piece: model.cut.pieces[leadIdx], batchCount: model.marqueePieces.count)
      } else if let j = model.selectedClipOverlay, model.cut.clipOverlays.indices.contains(j) {
        let batchCount = model.marqueeClipOverlays.contains(j) ? max(1, model.marqueeClipOverlays.count) : 1
        overlayInspector(index: j, overlay: model.cut.clipOverlays[j], batchCount: batchCount)
      } else if let leadOv = model.marqueeClipOverlays.sorted().first(where: { model.cut.clipOverlays.indices.contains($0) && !model.cut.clipOverlays[$0].photo })
                  ?? model.marqueeClipOverlays.sorted().first(where: { model.cut.clipOverlays.indices.contains($0) }) {
        batchOverlayInspector(leadIndex: leadOv, overlay: model.cut.clipOverlays[leadOv], batchCount: model.marqueeClipOverlays.count)
      } else if let j = model.selectedTrack, model.cut.tracks.indices.contains(j) {
        let batchCount = model.marqueeTracks.contains(j) ? max(1, model.marqueeTracks.count) : 1
        audioTrackInspector(index: j, track: model.cut.tracks[j], batchCount: batchCount)
      } else if let leadTr = model.marqueeTracks.sorted().first(where: { model.cut.tracks.indices.contains($0) }) {
        audioTrackInspector(index: leadTr, track: model.cut.tracks[leadTr], batchCount: model.marqueeTracks.count)
      } else if let j = model.selectedText, model.cut.texts.indices.contains(j) {
        if model.cut.texts[j].caption == true {
          scriptCaptionInspector(index: j, item: model.cut.texts[j])
        } else {
          textInspector(index: j, item: model.cut.texts[j])
        }
      } else if let line = model.selectedLine {
        captionInspector(line: line)
      } else if let lead = model.captionLines.first(where: { model.multiCaptions.contains($0.key) }) {
        // (captions picked by a marquee or Cmd/Shift clicks, none of them selected: the first stands for them)
        captionInspector(line: lead)
      } else if let j = model.selectedOverlay, model.cut.overlays.indices.contains(j) {
        stickerInspector(index: j, overlay: model.cut.overlays[j])
      } else {
        projectInspector
      }
    }
    .background(MacTheme.panelBg)
    .accessibilityIdentifier("mac.inspector")
    .onChange(of: inspectorSelectionKey) { _, _ in
      fadeDragIn = nil
      fadeDragOut = nil
      beatDensityDrag = nil
      velocityFreqDrag = nil
      velocitySpeedDrag = nil
      velocityIntensityDrag = nil
      captionSizeDrag = nil
      captionRotationDrag = nil
      captionOpacityDrag = nil
      captionLookDrag = nil
    }
    .alert("Save Color Preset", isPresented: Binding(
      get: { savePresetDraft != nil },
      set: { if !$0 { savePresetDraft = nil } }
    )) {
      TextField("Preset name", text: $savePresetName)
      Button("Cancel", role: .cancel) { savePresetDraft = nil }
      Button("Save") {
        if let draft = savePresetDraft {
          let p = savedPresets.save(
            name: savePresetName,
            values: AdjustPresets.trimmed(draft.values),
            maps: AdjustPresetControls.saved(draft.maps)
          )
          model.show("Saved preset “\(p.name)”", for: 1.8)
        }
        savePresetDraft = nil
      }
    } message: {
      Text("Reuse this grade across clips or from Adjustment › Presets.")
    }
    .alert("Rename Color Preset", isPresented: Binding(
      get: { renamingPreset != nil },
      set: { if !$0 { renamingPreset = nil } }
    )) {
      TextField("Preset name", text: $renamePresetName)
      Button("Cancel", role: .cancel) { renamingPreset = nil }
      Button("Save") {
        if let preset = renamingPreset {
          savedPresets.rename(preset.id, to: renamePresetName)
        }
        renamingPreset = nil
      }
    }
    .sheet(item: $analysisClip) { clip in
      if let analysis = model.store.analysis(for: clip.id) {
        ClipAnalysisView(clip: clip, analysis: analysis)
          .presentationDetents([.large])
          .macSheet(big: true)
      }
    }
  }

  private func gapInspector(index i: Int, piece: TimelineCut.Piece) -> some View {
    let locked = model.isRowLocked(.main, row: 0)
    return VStack(spacing: 0) {
      HStack {
        Text("Main Track Gap")
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(MacTheme.textPrimary)
        Spacer()
        Text(TimelineEditor.clock(piece.length))
          .font(.system(size: 11, weight: .medium).monospacedDigit())
          .foregroundStyle(MacTheme.accentText)
      }
      .padding(.horizontal, 14)
      .frame(height: MacTheme.headerHeight)
      .background(MacTheme.headerBg)
      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      VStack(alignment: .leading, spacing: 12) {
        Text("Empty silent black space created while Main Track Magnet is off. Close this gap to ripple downstream clips left.")
          .font(.system(size: 11))
          .foregroundStyle(MacTheme.textMuted)
          .fixedSize(horizontal: false, vertical: true)

        Button {
          model.closeGap(i)
        } label: {
          Label("Close Gap", systemImage: "rectangle.arrowtriangle.2.inward")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(MacTheme.accentForeground)
            .frame(maxWidth: .infinity).frame(height: 30)
            .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .disabled(locked)

        if model.cut.hasGaps {
          Button {
            model.closeAllGaps()
          } label: {
            Text("Close All Gaps")
              .font(.system(size: 11.5, weight: .medium))
              .foregroundStyle(MacTheme.textPrimary)
              .frame(maxWidth: .infinity).frame(height: 28)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
          }
          .buttonStyle(.plain)
          .disabled(locked)
        }
        Spacer(minLength: 0)
      }
      .padding(14)
    }
  }

  private func flushCompoundNameDraft() {
    guard let target = compoundDraftTarget,
          let cur = model.compounds.first(where: { $0.id == target.id }),
          !model.isCompoundLocked(cur) else { return }
    if compoundNameDraft != target.name {
      model.renameCompoundClip(target.id, to: compoundNameDraft)
      let latestName = model.compounds.first(where: { $0.id == target.id })?.name ?? compoundNameDraft
      compoundDraftTarget = (target.id, latestName)
      compoundNameDraft = latestName
    }
  }

  private func syncCompoundNameDraft(to compound: TimelineCut.CompoundClip) {
    flushCompoundNameDraft()
    let latest = model.compounds.first(where: { $0.id == compound.id }) ?? compound
    compoundDraftTarget = (latest.id, latest.name)
    compoundNameDraft = latest.name
  }

  private func compoundInspector(compound: TimelineCut.CompoundClip) -> some View {
    let members = model.cut.resolveCompound(compound)
    let locked = model.isCompoundLocked(compound)
    return VStack(spacing: 0) {
      singleTabHeader("Compound", badge: TimelineEditor.clock(members.duration))

      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          inspectorSection("Compound Clip") {
            VStack(alignment: .leading, spacing: 6) {
              Text("Name")
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.textSecondary)
              TextField("Compound Clip", text: $compoundNameDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(MacTheme.textPrimary)
                .tint(MacTheme.accent)
                .padding(.horizontal, 8).frame(height: 28)
                .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(compoundNameFocused ? MacTheme.accent : Color.white.opacity(0.08), lineWidth: 1))
                .focused($compoundNameFocused)
                .disabled(locked)
                .onAppear { syncCompoundNameDraft(to: compound) }
                .onChange(of: compound.id) { _, _ in syncCompoundNameDraft(to: compound) }
                .onChange(of: compound.name) { _, newName in
                  if !compoundNameFocused {
                    compoundDraftTarget = (compound.id, newName)
                    if compoundNameDraft != newName { compoundNameDraft = newName }
                  }
                }
                .onSubmit { flushCompoundNameDraft() }
                .onChange(of: compoundNameFocused) { _, foc in
                  if !foc { flushCompoundNameDraft() }
                }
                .onDisappear { flushCompoundNameDraft() }
            }

            HStack {
              Text("Span").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 62, alignment: .leading)
              Text("\(TimelineEditor.clock(members.from)) – \(TimelineEditor.clock(members.to))")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(MacTheme.textPrimary)
              Spacer()
            }

            HStack {
              Text("Layers").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 62, alignment: .leading)
              Text(compoundLayerSummary(members))
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.textSecondary)
              Spacer()
            }
          }

          inspectorSection("Edit Group") {
            Button {
              flushCompoundNameDraft()
              model.enterCompoundClip(compound.id)
            } label: {
              HStack(spacing: 6) {
                Image(systemName: "arrow.down.forward.and.arrow.up.backward")
                  .font(.system(size: 11, weight: .semibold))
                Text("Open Compound Clip")
                  .font(.system(size: 11.5, weight: .semibold))
              }
              .foregroundStyle(MacTheme.accentForeground)
              .frame(maxWidth: .infinity).frame(height: 30)
              .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)

            Button {
              model.ungroupCompoundClip(compound.id)
            } label: {
              HStack(spacing: 6) {
                Image(systemName: "square.stack.3d.up.slash")
                  .font(.system(size: 11, weight: .medium))
                Text("Ungroup (⇧⌥G)")
                  .font(.system(size: 11.5, weight: .medium))
              }
              .foregroundStyle(MacTheme.textPrimary)
              .frame(maxWidth: .infinity).frame(height: 28)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .disabled(locked)
            .opacity(locked ? 0.45 : 1)
          }

          inspectorSection("Quick Group Actions") {
            toolButton("Add Adjustment Layer", icon: "slider.horizontal.3") {
              model.addAdjustmentLayerForCompound(compound.id)
            }
            .disabled(locked || model.cut.pieces.isEmpty)
            toolButton("Toggle Group Mute", icon: "speaker.slash") {
              model.toggleCompoundMute(compound.id)
            }
            .disabled(locked)
          }
        }
      }

      HStack(spacing: 8) {
        footerButton("Duplicate", icon: "plus.square.on.square") { model.duplicateCompoundClip(compound.id) }
          .disabled(locked)
        Spacer()
        footerButton("Delete", icon: "trash", destructive: true) { model.deleteCompoundClip(compound.id) }
          .disabled(locked)
      }
      .padding(.horizontal, 12)
      .frame(height: 42)
      .background(MacTheme.headerBg)
    }
  }

  private func compoundLayerSummary(_ m: TimelineCut.CompoundMembers) -> String {
    var parts: [String] = []
    if !m.pieces.isEmpty { parts.append("\(m.pieces.count) main") }
    if !m.clipOverlays.isEmpty { parts.append("\(m.clipOverlays.count) overlay") }
    if !m.texts.isEmpty { parts.append("\(m.texts.count) text") }
    if !m.stickers.isEmpty { parts.append("\(m.stickers.count) sticker") }
    if !m.tracks.isEmpty { parts.append("\(m.tracks.count) audio") }
    return parts.isEmpty ? "Empty" : parts.joined(separator: " · ")
  }

  private var activePanelHeader: some View {
    HStack {
      Text(activePanelTitle)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(MacTheme.accentText)
        .lineLimit(1)
      Spacer()
      Button(action: actions.closeActivePanel) {
        Text("Done")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(MacTheme.accentForeground)
          .padding(.horizontal, 10).frame(height: 24)
          .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
      }
      .buttonStyle(.plain)
    }
    .padding(.horizontal, 12)
    .frame(height: MacTheme.headerHeight)
    .background(MacTheme.headerBg)
  }


  private func transitionInspector(cutIndex i: Int) -> some View {
    let current = model.cut.pieces[i].transition
    let cap = max(0.2, model.cut.transitionCap(i))
    let activeName = current.flatMap { tr in
      TransitionPanel.tabs.flatMap(\.kinds).first(where: { $0.kind == tr.kind })?.name ?? tr.kind.capitalized
    } ?? "None"

    return VStack(spacing: 0) {
      singleTabHeader("Transition", badge: current.map { String(format: "%.1fs", $0.dur) })

      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          inspectorSection(activeName, reset: current != nil ? {
            if let t = current {
              model.setTransition(.init(kind: t.kind, dur: min(TimelineCut.defaultLength(t.kind), cap)), play: true)
              model.settleTransition()
            }
          } : nil) {
            if let t = current {
              inspectorSliderRow("Duration",
                              value: Binding(get: { t.dur }, set: { d in
                                model.setTransition(.init(kind: t.kind, dur: min(cap, max(0.1, d))), play: false)
                              }),
                              range: 0.1...cap,
                              formatted: String(format: "%.1fs", t.dur),
                              onCommit: {
                                if model.cut.pieces.indices.contains(i), let cur = model.cut.pieces[i].transition {
                                  model.setTransition(cur, play: true)
                                }
                                model.settleTransition()   // (one step for the whole drag)
                              })
            } else {
              Text("Pick a transition below or from the Transitions tab.")
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.textMuted)
            }
          }

          inspectorSection("Quick Transitions") {
            let quick = TransitionPanel.tabs.first?.kinds ?? []
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
              tileChip("None", icon: "circle.slash", active: current == nil) {
                model.setTransition(nil, play: false)
                model.settleTransition()
              }
              ForEach(quick, id: \.kind) { k in
                tileChip(k.name, icon: k.icon, active: current?.kind == k.kind) {
                  guard EditorHostRuntime.shared.requestAssetAccess(.transition, id: k.kind, builtIn: true) else { return }
                  model.setTransition(.init(kind: k.kind, dur: min(TimelineCut.defaultLength(k.kind), cap)), play: true)
                  model.settleTransition()
                }
              }
            }
          }
        }
      }

      HStack(spacing: 8) {
        Button { model.setTransitionEverywhere(); model.settleTransition() } label: {
          Text("Apply to all")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(MacTheme.textPrimary)
            .padding(.horizontal, 10).frame(height: 26)
            .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .disabled(current == nil)
        .opacity(current == nil ? 0.45 : 1)

        if current != nil {
          Button { model.setTransition(nil, play: false); model.settleTransition() } label: {
            Text("Remove")
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(Color(red: 0.95, green: 0.36, blue: 0.36))
              .padding(.horizontal, 10).frame(height: 26)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
          }
          .buttonStyle(.plain)
        }

        Spacer()

        Button { model.closeTransition() } label: {
          Text("Done")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(MacTheme.accentForeground)
            .padding(.horizontal, 14).frame(height: 26)
            .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 12)
      .frame(height: 42)
      .background(MacTheme.headerBg)
    }
  }

  /// Desktop Inspector for a transition between two joined overlay clips (`OverlayTransitionBlock` tap).
  private func overlayTransitionInspector(into k: Int) -> some View {
    let current = model.cut.clipOverlays[k].transition
    let cap = max(0.2, model.cut.clipOverlayTransitionCap(k))
    let activeName = current.flatMap { tr in
      TransitionPanel.tabs.flatMap(\.kinds).first(where: { $0.kind == tr.kind })?.name ?? tr.kind.capitalized
    } ?? "None"

    return VStack(spacing: 0) {
      singleTabHeader("Overlay Transition", badge: current.map { String(format: "%.1fs", $0.dur) })

      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          inspectorSection(activeName, reset: current != nil ? {
            if let t = current {
              let base = model.cut
              model.resizeOverlayTransitionLive(k, dur: min(TimelineCut.defaultLength(t.kind), cap))
              model.commitTransitionResize(base: base)
            }
          } : nil) {
            if let t = current {
              inspectorSliderRow("Duration",
                              value: Binding(get: { t.dur }, set: { d in
                                if overlayTransitionDragBase == nil { overlayTransitionDragBase = model.cut }
                                model.resizeOverlayTransitionLive(k, dur: min(cap, max(0.1, d)))
                              }),
                              range: 0.1...cap,
                              formatted: String(format: "%.1fs", t.dur),
                              onCommit: {
                                if let base = overlayTransitionDragBase {
                                  model.commitTransitionResize(base: base)
                                  overlayTransitionDragBase = nil
                                }
                              })
            } else {
              Text("Pick a transition below or drag one from Transitions onto the overlay join.")
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.textMuted)
            }
          }

          inspectorSection("Quick Transitions") {
            let quick = TransitionPanel.tabs.first?.kinds ?? []
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
              tileChip("None", icon: "circle.slash", active: current == nil) {
                model.deleteOverlayTransition(k)
              }
              ForEach(quick, id: \.kind) { item in
                tileChip(item.name, icon: item.icon, active: current?.kind == item.kind) {
                  model.addOverlayTransition(item.kind, into: k)
                }
              }
            }
          }
        }
      }

      HStack(spacing: 8) {
        if current != nil {
          Button {
            model.deleteOverlayTransition(k)
            model.closeOverlayTransition()
          } label: {
            Text("Remove")
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(Color(red: 0.95, green: 0.36, blue: 0.36))
              .padding(.horizontal, 10).frame(height: 26)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
          }
          .buttonStyle(.plain)
        }
        Spacer()
        Button { model.closeOverlayTransition() } label: {
          Text("Done")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(MacTheme.accentForeground)
            .padding(.horizontal, 14).frame(height: 26)
            .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 12)
      .frame(height: 42)
      .background(MacTheme.headerBg)
    }
  }


  private func effectBlockInspector(index j: Int, block b: EditDocument.CreatorEffect) -> some View {
    let info = TimelineEditorModel.effectName(b)
    let template = CreatorEffects.template(b.kind)
    let keyed = !(b.keyframes ?? []).isEmpty
    let shown = model.cut.settledEffect(j, at: keyed ? model.time : b.from) ?? b

    return VStack(spacing: 0) {
      singleTabHeader("Video Effect", badge: String(format: "%.1fs", max(0, b.to - b.from)))

      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
      // ── Effect Adjustments (with 1-step joined Undo) ──
      inspectorSection(info.name, reset: template.map { tpl in
        {
          var reset = shown
          reset.options = tpl.defaults
          reset.images = []
          ownEffectJoinID = Int.random(in: 1...Int.max)
          if keyed {
            if model.playing { model.pause() }
            var kfResult = TimelineCut.KeyframeEdit.unchanged
            model.change("Reset Effect", remake: false) { c in
              guard let idx = c.effectIndex(id: reset.id) else { return false }
              kfResult = c.setEffect(idx, reset, at: model.time)
              return kfResult == .changed
            }
            model.keyframesFull(kfResult)
          } else {
            model.change("Reset Effect", remake: false) { c in
              guard let idx = c.effectIndex(id: reset.id) else { return false }
              let before = c.creatorEffects[idx]
              c.updateEffect(reset)
              return c.creatorEffects[idx] != before
            }
          }
        }
      }) {
        if let template {
          EffectSettings(
            template: template,
            effect: Binding(get: { shown }, set: { updated in
              var hasher = Hasher()
              hasher.combine(ownEffectJoinID)
              hasher.combine(b.id)
              if keyed { hasher.combine(Int((model.time * 100).rounded())) }
              let joinID = hasher.finalize()
              if keyed {
                if model.playing { model.pause() }
                var kfResult = TimelineCut.KeyframeEdit.unchanged
                model.change("Adjust", remake: false, joining: joinID) { c in
                  guard let idx = c.effectIndex(id: updated.id) else { return false }
                  kfResult = c.setEffect(idx, updated, at: model.time)
                  return kfResult == .changed
                }
                model.keyframesFull(kfResult)
              } else {
                model.change("Adjust", remake: false, joining: joinID) { c in
                  guard let idx = c.effectIndex(id: updated.id) else { return false }
                  let before = c.creatorEffects[idx]
                  c.updateEffect(updated)
                  return c.creatorEffects[idx] != before
                }
              }
            }),
            editing: $effectFieldFocused,
            inline: true
          )
          .tint(MacTheme.accent)
        } else {
          emptyHint("No adjustable parameters for this effect.")
        }
      }
      .onChange(of: b.id) { _, _ in
        ownEffectJoinID = Int.random(in: 1...Int.max)
      }

          inspectorSection("Object") {
            let isAll = b.onAllVideos
            let overlayID = b.overlayID
            VStack(spacing: 6) {
              HStack(spacing: 6) {
                optionPill("Main video", active: !isAll && overlayID == nil) {
                  model.setEffectObject(allVideos: false)
                }
                optionPill("All videos", active: isAll) {
                  model.setEffectObject(allVideos: true)
                }
              }
              if !model.cut.clipOverlays.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                  ForEach(model.cut.clipOverlays.indices, id: \.self) { ovIdx in
                    let ov = model.cut.clipOverlays[ovIdx]
                    optionPill("Overlay \(ovIdx + 1)", active: overlayID != nil && overlayID == ov.id) {
                      model.setEffectObject(overlay: ovIdx)
                    }
                  }
                }
              }
            }
          }

          if b.onAllVideos {
            inspectorSection("Layer Order") {
              inlineLayerOrderRow()
            }
          }
        }
      }

      HStack(spacing: 6) {
        footerButton("Duplicate", icon: "plus.square.on.square") { model.duplicateEffectBlock() }
        Spacer()
        footerButton("Delete", icon: "trash", destructive: true) { model.deleteEffectBlock() }
      }
      .padding(.horizontal, 12)
      .frame(height: 42)
      .background(MacTheme.headerBg)
    }
  }

  // MARK: - Graphic Clip Inspector (Native Timeline Graphics Lane)

  private func graphicClipInspector(index j: Int, clip g: EditDocument.GraphicClip) -> some View {
    let dur = max(0, g.to - g.from)
    let blendModes: [(id: String?, label: String)] = [
      (nil, "Normal"), ("screen", "Screen"), ("multiply", "Multiply"), ("overlay", "Overlay"),
      ("lighten", "Lighten"), ("darken", "Darken"), ("hardLight", "Hard Light"), ("softLight", "Soft Light"),
      ("colorDodge", "Color Dodge"), ("colorBurn", "Color Burn"), ("difference", "Difference")
    ]
    return VStack(spacing: 0) {
      singleTabHeader("Graphic", badge: String(format: "%.1fs", dur))

      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          inspectorSection("Clip") {
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Text("Name").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary)
                Spacer()
                TextField("Graphic", text: Binding(
                  get: { model.cut.graphicClips.indices.contains(j) ? model.cut.graphicClips[j].displayName : g.displayName },
                  set: { model.renameGraphicClip($0) }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11))
                .frame(maxWidth: 165)
              }
              HStack {
                Text("Timing").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary)
                Spacer()
                Text(String(format: "%.2fs – %.2fs", g.from, g.to))
                  .font(.system(size: 11, design: .monospaced)).foregroundStyle(MacTheme.textPrimary)
              }
              if (g.srcIn ?? 0) > 0.005 {
                HStack {
                  Text("Local Start").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary)
                  Spacer()
                  Text(String(format: "+%.2fs", g.srcIn ?? 0))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(MacTheme.textSecondary)
                }
              }
              Toggle(isOn: Binding(
                get: { model.cut.graphicClips.indices.contains(j) ? model.cut.graphicClips[j].disabled != true : g.disabled != true },
                set: { enabled in
                  guard model.cut.graphicClips.indices.contains(j) else { return }
                  if (model.cut.graphicClips[j].disabled != true) != enabled { model.toggleGraphicClipDisabled() }
                }
              )) {
                Text("Visible").font(.system(size: 11)).foregroundStyle(MacTheme.textPrimary)
              }
              .tint(MacTheme.accent)
            }
          }

          // (a card, chips, lower third, phone, piece or title drawn as its block is drawn where its block puts it: no
          // place, turn or fade of its own yet)
          if !g.isBlock {
          inspectorSection("Transform", reset: {
            model.setGraphicClipTransform(x: 0.5, y: 0.5, size: 1.0, rotate: 0, opacity: 1.0, blend: .some(nil))
          }) {
            VStack(spacing: 8) {
              graphicSliderRow("Scale", value: (g.size ?? 1) * 100, range: 10...250, unit: "%") { v in
                model.setGraphicClipTransform(size: v / 100)
              }
              graphicSliderRow("Position X", value: (g.x ?? 0.5) * 100, range: 0...100, unit: "%") { v in
                model.setGraphicClipTransform(x: v / 100)
              }
              graphicSliderRow("Position Y", value: (g.y ?? 0.5) * 100, range: 0...100, unit: "%") { v in
                model.setGraphicClipTransform(y: v / 100)
              }
              graphicSliderRow("Rotation", value: g.rotate ?? 0, range: -180...180, unit: "°") { v in
                model.setGraphicClipTransform(rotate: v)
              }
              graphicSliderRow("Opacity", value: (g.opacity ?? 1) * 100, range: 0...100, unit: "%") { v in
                model.setGraphicClipTransform(opacity: v / 100)
              }
              HStack {
                Text("Blend").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary)
                Spacer()
                Picker("Blend", selection: Binding(
                  get: { model.cut.graphicClips.indices.contains(j) ? (model.cut.graphicClips[j].blend ?? "") : (g.blend ?? "") },
                  set: { next in model.setGraphicClipTransform(blend: .some(next.isEmpty ? nil : next)) }
                )) {
                  ForEach(blendModes, id: \.label) { item in
                    Text(item.label).tag(item.id ?? "")
                  }
                }
                .labelsHidden()
                .pickerStyle(.menu)
              }
            }
          }
          }

          inspectorSection("Layer Order") {
            inlineLayerOrderRow()
          }
        }
      }

      HStack(spacing: 6) {
        footerButton("Split", icon: "square.split.2x1") { model.splitGraphicClip() }
          .disabled(!model.canSplitGraphicClip)
        footerButton("Duplicate", icon: "plus.square.on.square") { model.duplicateGraphicClip() }
        Spacer()
        footerButton("Delete", icon: "trash", destructive: true) { model.deleteGraphicClip() }
      }
      .padding(.horizontal, 12)
      .frame(height: 42)
      .background(MacTheme.headerBg)
    }
  }

  private func graphicSliderRow(_ label: String, value: Double, range: ClosedRange<Double>, unit: String, onChange: @escaping (Double) -> Void) -> some View {
    VStack(spacing: 2) {
      HStack {
        Text(label).font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary)
        Spacer()
        Text("\(Int(value.rounded()))\(unit)").font(.system(size: 11, design: .monospaced)).foregroundStyle(MacTheme.textPrimary)
      }
      Slider(value: Binding(get: { min(max(value, range.lowerBound), range.upperBound) }, set: onChange), in: range)
        .tint(MacTheme.accent)
    }
  }


  private func filterBlockInspector(index j: Int, block b: EditDocument.FilterBlock) -> some View {
    let title = TimelineEditorModel.filterBlockName(b)
    return VStack(spacing: 0) {
      singleTabHeader(b.isAdjust ? "Adjustment" : "Filter", badge: String(format: "%.1fs", max(0, b.to - b.from)))

      if b.isAdjust {
        let tabs: [MacAdjustSubTab] = [.basic, .hsl, .curves, .wheel]
        let activeTab = tabs.contains(desktop.adjustSubTab) ? desktop.adjustSubTab : .basic
        subTabStrip(items: tabs, active: activeTab, title: \.title) { desktop.adjustSubTab = $0 }
      }

      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          if b.isAdjust {
            let tabs: [MacAdjustSubTab] = [.basic, .hsl, .curves, .wheel]
            let activeTab = tabs.contains(desktop.adjustSubTab) ? desktop.adjustSubTab : .basic
            switch activeTab {
            case .basic:
              inlineLUTSection(
                currentName: b.grade.filter,
                currentBuiltin: b.grade.filterBuiltin ?? false,
                strength: b.grade.filterAmount ?? 1.0,
                liveStrength: { model.cut.filterBlocks.indices.contains(j) ? (model.cut.filterBlocks[j].grade.filterAmount ?? 1.0) : (b.grade.filterAmount ?? 1.0) },
                armKey: "fb:" + b.id,
                onPick: { name, builtin in
                  model.filterLookChange(editing: false, name: name ?? "LUT off", kind: "adjust") { g in
                    g.filter = name
                    g.filterBuiltin = name == nil ? nil : builtin
                    if name != nil && g.filterAmount == nil { g.filterAmount = 1.0 }
                  }
                },
                onStrength: { v, editing in
                  model.filterLookChange(editing: editing, name: "LUT strength", kind: "adjust") { g in
                    g.filterAmount = v
                  }
                }
              )
              let vals = b.grade.adjustValues
              adjustGroupsView(
                values: vals,
                liveValues: { model.cut.filterBlocks.indices.contains(j) ? model.cut.filterBlocks[j].grade.adjustValues : vals },
                onChange: { key, val, editing in
                  model.adjustBlock(key, val, editing: editing)
                },
                onResetGroup: { keys in
                  model.filterLookChange(editing: false, name: "Reset Adjust", kind: "adjust") { g in
                    for k in keys { g = g.adjusting(k, nil) }
                  }
                }
              )
            case .hsl:
              inspectorSection("HSL Color", reset: {
                model.filterLookChange(editing: false, name: "Reset HSL", kind: "adjust") { g in
                  for name in Adjust.hslColours { g = g.adjustingMap("hsl", name, nil) }
                }
              }) {
                HSLScreen(values: b.grade.adjustMaps["hsl"] ?? [:], desktop: true) { name, v, editing in
                  model.filterLookChange(editing: editing, name: "HSL", kind: "adjust") { g in
                    g = g.adjustingMap("hsl", name, v)
                  }
                }
              }
            case .curves:
              inspectorSection("Curves", reset: {
                model.filterLookChange(editing: false, name: "Reset Curves", kind: "adjust") { g in
                  for ch in Adjust.curveNames { g = g.adjustingMap("curves", ch, nil, resting: CurvesScreen.straight) }
                }
              }) {
                CurvesScreen(values: b.grade.adjustMaps["curves"] ?? [:]) { name, v, editing in
                  model.filterLookChange(editing: editing, name: "Curves", kind: "adjust") { g in
                    g = g.adjustingMap("curves", name, v, resting: CurvesScreen.straight)
                  }
                }
              }
            case .wheel:
              inspectorSection("Color Wheels", reset: {
                model.filterLookChange(editing: false, name: "Reset Wheels", kind: "adjust") { g in
                  for w in Adjust.wheelNames { g = g.adjustingMap("wheels", w, nil) }
                }
              }) {
                WheelsScreen(values: b.grade.adjustMaps["wheels"] ?? [:]) { name, v, editing in
                  model.filterLookChange(editing: editing, name: "Color Wheels", kind: "adjust") { g in
                    g = g.adjustingMap("wheels", name, v)
                  }
                }
              }
            case .filter:
              EmptyView()
            }
          } else {
            let amount = b.grade.filterAmount ?? 1.0
            inspectorSection(title, reset: {
              model.filterLookChange(editing: false, name: "Filter strength", kind: "filter") { g in
                g.filterAmount = 1.0
              }
            }) {
              inspectorSliderRow("Strength",
                              value: Binding(get: { amount }, set: { v in
                                model.filterLookChange(editing: true, name: "Filter strength", kind: "filter") { g in
                                  g.filterAmount = v
                                }
                              }),
                              range: 0...1,
                              displayScale: 100,
                              formatted: "\(Int((amount * 100).rounded()))%",
                              onCommit: {
                                let finalVal = model.cut.filterBlocks.indices.contains(j) ? (model.cut.filterBlocks[j].grade.filterAmount ?? 1.0) : amount
                                model.filterLookChange(editing: false, name: "Filter strength", kind: "filter") { g in
                                  g.filterAmount = finalVal
                                }
                              })
            }

            if !Filters.all.isEmpty {                  // (only with built-in filters to switch to)
              inspectorSection("Switch Filter") {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                  ForEach(Filters.all, id: \.name) { f in
                    let on = b.grade.filter == f.name && b.grade.filterBuiltin == true
                    filterThumbTile(f.name, thumb: model.filterThumb(f.name, builtIn: true), active: on) {
                      guard EditorHostRuntime.shared.requestAssetAccess(.filter, id: f.name, builtIn: true) else { return }
                      model.filterLookChange(editing: false, name: f.name, kind: "filter", rename: f.name) { g in
                        g.filter = f.name
                        g.filterBuiltin = true
                        if g.filterAmount == nil { g.filterAmount = 1.0 }
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }

      HStack(spacing: 6) {
        footerButton("Duplicate", icon: "plus.square.on.square") { model.duplicateFilterBlock() }
        if b.isAdjust {
          let shownTab: MacAdjustSubTab = desktop.adjustSubTab == .filter ? .basic : desktop.adjustSubTab
          footerButton("Reset", icon: "arrow.counterclockwise") {
            resetAdjustLayerTab(shownTab)
          }
          .help("Reset the \(shownTab.title) tab")
          beforeAfterCompare(compact: true)               // (five buttons already share this row: the eye alone)
          Spacer()
          let canSave = AdjustPresets.adjusted(b.grade.adjustValues, maps: b.grade.adjustMaps)
          Button {
            savePresetName = savedPresets.nextName
            savePresetDraft = (b.grade.adjustValues, b.grade.adjustMaps)
          } label: {
            Text("Save as Preset")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(MacTheme.accentForeground)
              .padding(.horizontal, 10).frame(height: 26)
              .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
          }
          .buttonStyle(.plain)
          .disabled(!canSave)
          .opacity(canSave ? 1 : 0.4)
        } else {
          Spacer()
        }
        footerButton("Delete", icon: "trash", destructive: true) { model.deleteFilterBlock() }
      }
      .padding(.horizontal, 12)
      .frame(height: 42)
      .background(MacTheme.headerBg)
    }
  }

  /// The adjustment layer's footer Reset: only the tab that's showing (its sliders, HSL, curves or wheels), as that tab's
  /// own Reset; the other tabs keep their work.
  private func resetAdjustLayerTab(_ tab: MacAdjustSubTab) {
    switch tab {
    case .basic, .filter:
      model.resetBlockAdjust(slidersOnly: true)
    case .hsl:
      model.filterLookChange(editing: false, name: "Reset HSL", kind: "adjust") { g in
        for name in Adjust.hslColours { g = g.adjustingMap("hsl", name, nil) }
      }
    case .curves:
      model.filterLookChange(editing: false, name: "Reset Curves", kind: "adjust") { g in
        for ch in Adjust.curveNames { g = g.adjustingMap("curves", ch, nil, resting: CurvesScreen.straight) }
      }
    case .wheel:
      model.filterLookChange(editing: false, name: "Reset Wheels", kind: "adjust") { g in
        for w in Adjust.wheelNames { g = g.adjustingMap("wheels", w, nil) }
      }
    }
  }

  // MARK: - Main Clip Inspector (Video | Audio | Speed | Animation | Adjustment)

  private func clipInspector(index i: Int, piece p: TimelineCut.Piece, batchCount: Int = 1) -> some View {
    VStack(spacing: 0) {
      topSectionTabs

      subTabBarForClipSection(isOverlay: false)

      if batchCount > 1 {
        HStack(spacing: 6) {
          Image(systemName: "square.stack.3d.up.fill")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(MacTheme.accentText)
          Text("Editing \(batchCount) selected clips")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
          Spacer()
        }
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(MacTheme.toggleWell)
        Rectangle().fill(MacTheme.hairline).frame(height: 1)
      }

      // (the reader only: a dropped effect's sliders are scrolled to, scrollToOwnEffect; its rows aren't indented for it)
      ScrollViewReader { ownEffectScroll in
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          switch desktop.inspectorSection {
          case .video:
            switch desktop.videoSubTab {
            case .basic: clipVideoBasicControls(i: i, p: p)
            case .cutout: inlineRemoveBGControls(photo: p.photo, showsGrounds: true)
            case .mask: inlineMaskControls()
            case .canvas: inlineCanvasControls()
            }
          case .audio:
            switch desktop.audioSubTab {
            case .basic: clipAudioBasicControls(i: i, p: p)
            case .voice: inlineVoiceChangerControls(activeFilter: p.voiceFilter, disabled: p.photo)
            }
          case .speed:
            switch desktop.speedSubTab {
            case .standard: clipSpeedStandardControls(i: i, p: p)
            case .curve: clipSpeedCurveControls(index: i, isOverlay: false, photo: p.photo)
            }
          case .animation:
            inlineAnimationControls(clipLength: p.length, activeCombo: p.combo)
          case .adjust:
            switch desktop.adjustSubTab {
            case .basic:
              MacInlineHistogramView(model: model, desktop: desktop)
              inlineSmartColorTools(maps: p.maps)
              inlineLUTSection(
                currentName: p.filter,
                currentBuiltin: p.filterBuiltin,
                strength: p.filterAmount,
                // (at the playhead, where a keyframed clip's strength was just set)
                liveStrength: { model.cut.pieces.indices.contains(i) ? model.cut.filterAmount(i, at: model.time) : p.filterAmount },
                armKey: "p:\(i)",
                onPick: { name, builtin in model.setFilter(name, builtIn: builtin) },
                onStrength: { v, editing in model.setFilterAmount(v, editing: editing) }
              )
              inlineCameraLogSection(currentValues: p.adjust, currentMaps: p.maps)
              adjustGroupsView(
                values: model.selectedAdjust,
                liveValues: { model.selectedAdjust },
                keyframeable: true,
                onChange: { key, val, editing in model.adjust(key, val, editing: editing) },
                onResetGroup: { keys in
                  model.resetAdjustKeys(keys)
                }
              )
              inlineAdjustProTools(isOverlay: false)
            case .hsl:
              inspectorSection("HSL Color", reset: { model.resetMap("hsl") }) {
                HSLScreen(values: p.maps["hsl"] ?? [:], desktop: true) { name, v, editing in
                  model.adjustMap("hsl", name, v, editing: editing)
                }
              }
            case .curves:
              inspectorSection("Curves", reset: { model.resetMap("curves") }) {
                CurvesScreen(values: p.maps["curves"] ?? [:]) { name, v, editing in
                  model.adjustMap("curves", name, v, resting: CurvesScreen.straight, editing: editing)
                }
              }
            case .wheel:
              inspectorSection("Color Wheels", reset: { model.resetMap("wheels") }) {
                WheelsScreen(values: p.maps["wheels"] ?? [:]) { name, v, editing in
                  model.adjustMap("wheels", name, v, editing: editing)
                }
              }
            case .filter:
              inlineClipFilterControls(filterName: p.filter, filterBuiltin: p.filterBuiltin, amount: p.filterAmount, isOverlay: false)
            }
          }
        }
      }
      .onAppear { scrollToOwnEffect(ownEffectScroll, appearing: true) }
      .onChange(of: desktop.ownEffectRevealCounter) { _, _ in scrollToOwnEffect(ownEffectScroll, appearing: false) }
      }

      // Compact bottom footer for Adjustment (Reset icon, Apply all, Compare, Save Preset)
      if desktop.inspectorSection == .adjust && desktop.adjustSubTab != .filter {
        let canSave = AdjustPresets.adjusted(p.adjust, maps: p.maps)
        HStack(spacing: 6) {
          Button { model.resetAdjust() } label: {
            Image(systemName: "arrow.counterclockwise")
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(MacTheme.textPrimary)
              .frame(width: 28, height: 26)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
          }
          .buttonStyle(.plain)
          .help("Reset Adjustments")
          footerButton("Apply all", icon: "square.stack.3d.up") { model.applyAdjustToAll() }
          beforeAfterCompareButton
          Spacer(minLength: 2)
          Button {
            savePresetName = savedPresets.nextName
            savePresetDraft = (p.adjust, p.maps)
          } label: {
            Text("Save Preset")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(MacTheme.accentForeground)
              .lineLimit(1)
              .padding(.horizontal, 10).frame(height: 26)
              .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
          }
          .buttonStyle(.plain)
          .disabled(!canSave)
          .opacity(canSave ? 1 : 0.4)
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(MacTheme.headerBg)
      }
    }
  }


  /// Dedicated batch overlay inspector shown when marquee-selecting overlays (`selectedClipOverlay == nil`),
  /// exposing only batch-capable overlay controls (Transform, Volume, Normalize Loudness, Stereo Channels, Deactivate).
  private func batchOverlayInspector(leadIndex j: Int, overlay o: TimelineCut.ClipOverlayItem, batchCount: Int) -> some View {
    let videoCount = model.marqueeClipOverlays.filter { model.cut.clipOverlays.indices.contains($0) && !model.cut.clipOverlays[$0].photo }.count
    return VStack(spacing: 0) {
      singleTabHeader("Overlays", badge: "\(batchCount) selected")

      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          // Scale, Position and Rotate for all of them at once: the lead's rows, each change written to every one
          // selected (TimelineEditorModel.setLayerPlace). Flip and Crop act on one, so they aren't here.
          HStack(spacing: 6) {
            Image(systemName: "square.on.square")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(MacTheme.accentText)
            Text("\(batchCount) overlays selected — Transform applies to all")
              .font(.system(size: 10.5, weight: .medium))
              .foregroundStyle(MacTheme.textPrimary)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 12).padding(.vertical, 6)
          .background(MacTheme.accent.opacity(0.12))
          Rectangle().fill(MacTheme.subtleLine).frame(height: 1)
          inlineLayerTransformSection(
            layerID: TimelineEditorModel.clipOverlayID(j),
            sizeRange: 0.05...TimelineCut.largestZoom,
            sliderSizeRange: 0.1...2.5,
            sizeAsPercent: true,
            scaleReferenceSize: model.clipOverlayFitSize(j),
            extraTransformRow: { EmptyView() }
          )

          if videoCount > 0 {
            let vol = model.cut.clipOverlayVolume(j)
            inspectorSection("Volume", reset: {
              model.beginPanel("Volume"); model.setClipOverlayVolume(1); model.endPanel("Volume")
            }) {
              inspectorSliderRow("Volume",
                              value: Binding(get: { Self.volumeToDb(vol) }, set: { model.setClipOverlayVolume(Self.dbToVolume($0)) }),
                              range: -60...20,
                              formatted: Self.formatVolumeDb(vol),
                              onStart: { model.beginPanel("Volume") },
                              onCommit: { model.endPanel("Volume") })
            }
            inlineNormalizeLoudnessSection(batchCount: videoCount)
            inlineAudioChannelsSection(current: o.channelMode) { mode in
              model.setChannelMode(mode)
            }
          } else {
            emptyHint("Selected photo overlays don't have audio tracks.")
          }

          inspectorSection("Selection Actions") {
            toolButton(o.disabled ? "Activate Overlays (V)" : "Deactivate Overlays (V)", icon: o.disabled ? "eye" : "eye.slash") {
              model.toggleDeactivateActiveSelection()
            }
            if model.marqueeTotalCount >= 2 {
              toolButton("Group Selected (⌘G)", icon: "link") {
                model.groupActiveSelection()
              }
            }
          }
        }
      }
    }
  }

  private func overlayInspector(index j: Int, overlay o: TimelineCut.ClipOverlayItem, batchCount: Int = 1) -> some View {
    VStack(spacing: 0) {
      topSectionTabs

      subTabBarForClipSection(isOverlay: true)

      if batchCount > 1 {
        HStack(spacing: 6) {
          Image(systemName: "square.stack.3d.up.fill")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(MacTheme.accentText)
          Text("Editing \(batchCount) selected overlays")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
          Spacer()
        }
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(MacTheme.toggleWell)
        Rectangle().fill(MacTheme.hairline).frame(height: 1)
      }

      // (the reader only: a dropped effect's sliders are scrolled to, scrollToOwnEffect; its rows aren't indented for it)
      ScrollViewReader { ownEffectScroll in
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          switch desktop.inspectorSection {
          case .video:
            switch desktop.videoSubTab {
            case .basic: overlayVideoBasicControls(j: j, o: o)
            case .cutout: inlineRemoveBGControls(photo: o.photo, showsGrounds: false)
            case .mask: inlineMaskControls()
            case .canvas: emptyHint("Canvas background applies to the main track.")
            }
          case .audio:
            switch desktop.audioSubTab {
            case .basic: overlayAudioBasicControls(j: j, o: o, batchCount: batchCount)
            case .voice: inlineVoiceChangerControls(activeFilter: o.voiceFilter, disabled: o.photo)
            }
          case .speed:
            switch desktop.speedSubTab {
            case .standard: overlaySpeedStandardControls(j: j, o: o)
            case .curve: clipSpeedCurveControls(index: j, isOverlay: true, photo: o.photo)
            }
          case .animation:
            inlineAnimationControls(clipLength: o.length, activeCombo: o.combo)
          case .adjust:
            switch desktop.adjustSubTab {
            case .basic:
              MacInlineHistogramView(model: model, desktop: desktop)
              inlineSmartColorTools(maps: o.maps)
              inlineLUTSection(
                currentName: o.filter,
                currentBuiltin: o.filterBuiltin,
                strength: o.filterAmount,
                liveStrength: { model.cut.clipOverlays.indices.contains(j) ? model.cut.clipOverlays[j].filterAmount : o.filterAmount },
                armKey: "o:\(o.tag.value)",
                onPick: { name, builtin in model.setFilter(name, builtIn: builtin) },
                onStrength: { v, editing in model.setFilterAmount(v, editing: editing) }
              )
              inlineCameraLogSection(currentValues: o.adjust, currentMaps: o.maps)
              adjustGroupsView(
                values: model.selectedAdjust,
                liveValues: { model.selectedAdjust },
                keyframeable: true,
                onChange: { key, val, editing in model.adjust(key, val, editing: editing) },
                onResetGroup: { keys in
                  model.resetAdjustKeys(keys)
                }
              )
              inlineAdjustProTools(isOverlay: true)
            case .hsl:
              inspectorSection("HSL Color", reset: { model.resetMap("hsl") }) {
                HSLScreen(values: o.maps["hsl"] ?? [:], desktop: true) { name, v, editing in
                  model.adjustMap("hsl", name, v, editing: editing)
                }
              }
            case .curves:
              inspectorSection("Curves", reset: { model.resetMap("curves") }) {
                CurvesScreen(values: o.maps["curves"] ?? [:]) { name, v, editing in
                  model.adjustMap("curves", name, v, resting: CurvesScreen.straight, editing: editing)
                }
              }
            case .wheel:
              inspectorSection("Color Wheels", reset: { model.resetMap("wheels") }) {
                WheelsScreen(values: o.maps["wheels"] ?? [:]) { name, v, editing in
                  model.adjustMap("wheels", name, v, editing: editing)
                }
              }
            case .filter:
              inlineClipFilterControls(filterName: o.filter, filterBuiltin: o.filterBuiltin, amount: o.filterAmount, isOverlay: true)
            }
          }
        }
      }
      .onAppear { scrollToOwnEffect(ownEffectScroll, appearing: true) }
      .onChange(of: desktop.ownEffectRevealCounter) { _, _ in scrollToOwnEffect(ownEffectScroll, appearing: false) }
      }

      if desktop.inspectorSection == .adjust && desktop.adjustSubTab != .filter {
        let canSave = AdjustPresets.adjusted(o.adjust, maps: o.maps)
        HStack(spacing: 6) {
          Button { model.resetAdjust() } label: {
            Image(systemName: "arrow.counterclockwise")
              .font(.system(size: 12, weight: .medium))
              .foregroundStyle(MacTheme.textPrimary)
              .frame(width: 28, height: 26)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
          }
          .buttonStyle(.plain)
          .help("Reset Adjustments")
          footerButton("Apply all", icon: "square.stack.3d.up") { model.applyAdjustToAll() }
          beforeAfterCompareButton
          Spacer(minLength: 2)
          Button {
            savePresetName = savedPresets.nextName
            savePresetDraft = (o.adjust, o.maps)
          } label: {
            Text("Save Preset")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(MacTheme.accentForeground)
              .lineLimit(1)
              .padding(.horizontal, 10).frame(height: 26)
              .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
          }
          .buttonStyle(.plain)
          .disabled(!canSave)
          .opacity(canSave ? 1 : 0.4)
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(MacTheme.headerBg)
      }
    }
  }

  private var topSectionTabs: some View {
    VStack(spacing: 0) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 14) {
          ForEach(MacInspectorSection.allCases) { sec in
            let on = desktop.inspectorSection == sec
            Button { desktop.inspectorSection = sec } label: {
              VStack(spacing: 0) {
                Spacer(minLength: 0)
                Text(sec.title)
                  .font(.system(size: 12, weight: on ? .semibold : .regular))
                  .foregroundStyle(on ? MacTheme.accentText : MacTheme.textSecondary)
                Spacer(minLength: 0)
                Rectangle()
                  .fill(on ? MacTheme.accent : Color.clear)
                  .frame(height: 2)
              }
              .frame(height: MacTheme.headerHeight)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 14)
      }
      .frame(height: MacTheme.headerHeight)
      .background(MacTheme.headerBg)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)
    }
  }

  @ViewBuilder private func subTabBarForClipSection(isOverlay: Bool) -> some View {
    switch desktop.inspectorSection {
    case .video:
      let tabs: [MacVideoSubTab] = isOverlay ? [.basic, .cutout, .mask] : MacVideoSubTab.allCases
      subTabStrip(items: tabs, active: desktop.videoSubTab, title: \.title) { desktop.videoSubTab = $0 }
    case .audio:
      subTabStrip(items: MacAudioSubTab.allCases, active: desktop.audioSubTab, title: \.title) { desktop.audioSubTab = $0 }
    case .speed:
      subTabStrip(items: MacSpeedSubTab.allCases, active: desktop.speedSubTab, title: \.title) { desktop.speedSubTab = $0 }
    case .animation:
      subTabStrip(items: MacAnimSubTab.allCases, active: desktop.animSubTab, title: \.title) { desktop.animSubTab = $0 }
    case .adjust:
      subTabStrip(items: MacAdjustSubTab.allCases, active: desktop.adjustSubTab, title: \.title) { desktop.adjustSubTab = $0 }
    }
  }

  private func subTabStrip<T: Identifiable & Equatable>(items: [T], active: T, title: KeyPath<T, String>, pick: @escaping (T) -> Void) -> some View {
    VStack(spacing: 0) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 12) {
          ForEach(items) { item in
            let on = item == active
            Button { pick(item) } label: {
              Text(item[keyPath: title])
                .font(.system(size: 11.5, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? MacTheme.accentText : MacTheme.textSecondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.vertical, 8)
                .overlay(alignment: .bottom) {
                  if on { Rectangle().fill(MacTheme.accent).frame(height: 1.5) }
                }
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 14)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(MacTheme.panelBg)
      Rectangle().fill(MacTheme.subtleLine).frame(height: 1)
    }
  }

  // MARK: - Video › Basic (Main Clip & Overlay)

  @ViewBuilder private func clipVideoBasicControls(i: Int, p: TimelineCut.Piece) -> some View {
    let xf = model.selectedTransform
    let W = max(1.0, Double(model.frameSize.width))
    let H = max(1.0, Double(model.frameSize.height))
    let reach = max(1.0, xf.zoom ?? 1)
    // (the desktop's Position: two units to a project pixel, Y counting up; PositionUnits.desktopShown)
    let acrossX: Double = 2 * reach * W
    let acrossY: Double = 2 * reach * H
    let shownX = PositionUnits.desktopShown(xf.x ?? 0, y: false)
    let shownY = PositionUnits.desktopShown(xf.y ?? 0, y: true)

    if model.marqueePieces.count > 1 {
      HStack(spacing: 6) {
        Image(systemName: "square.on.square")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(MacTheme.accentText)
        Text("\(model.marqueePieces.count) clips selected — Transform applies to all")
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(MacTheme.textPrimary)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 12).padding(.vertical, 6)
      .background(MacTheme.accent.opacity(0.12))
      Rectangle().fill(MacTheme.subtleLine).frame(height: 1)
    }

    inspectorSection("Transform", keyframeNav: true, reset: {
      model.resetTransformPlace()
    }) {
      inspectorSliderRow("Scale",
                      value: Binding(get: { xf.zoom ?? 1 }, set: { model.setTransform("zoom", $0, editing: true) }),
                      range: 0.1...TimelineCut.largestZoom,
                      sliderRange: 0.1...5.0,
                      displayScale: 100,
                      formatted: "\(Int(((xf.zoom ?? 1) * 100).rounded()))%",
                      keyframeable: true,
                      onCommit: { model.setTransform("zoom", model.selectedTransform.zoom ?? 1, editing: false) })

      InspectorDualScrubRow(
        label: "Position",
        xValue: Binding(
          get: { shownX },
          set: { v in model.setTransform("x", PositionUnits.desktopPixels(v, y: false), editing: true) }
        ),
        yValue: Binding(
          get: { shownY },
          set: { v in model.setTransform("y", PositionUnits.desktopPixels(v, y: true), editing: true) }
        ),
        xRange: -acrossX...acrossX,
        yRange: -acrossY...acrossY,
        xFormatted: "\(Int(shownX.rounded()))",
        yFormatted: "\(Int(shownY.rounded()))",
        keyframeModel: model,
        onCommitX: {
          model.setTransform("x", model.selectedTransform.x ?? 0, editing: false)
        },
        onCommitY: {
          model.setTransform("y", model.selectedTransform.y ?? 0, editing: false)
        }
      )

      inspectorSliderRow("Rotate",
                      value: Binding(get: { xf.rotate ?? 0 }, set: { model.setTransform("rotate", $0, editing: true) }),
                      range: -180...180,
                      formatted: "\(Int((xf.rotate ?? 0).rounded()))°",
                      keyframeable: true,
                      onCommit: { model.setTransform("rotate", model.selectedTransform.rotate ?? 0, editing: false) })

      canvasAlignRow { align in
        let zoom = max(0.1, model.selectedTransform.zoom ?? 1)
        switch align {
        case .left:
          model.setTransform("x", (zoom - 1) * W / 2, editing: false)
        case .centerH:
          model.setTransform("x", 0, editing: false)
        case .right:
          model.setTransform("x", (1 - zoom) * W / 2, editing: false)
        case .top:
          model.setTransform("y", (zoom - 1) * H / 2, editing: false)
        case .centerV:
          model.setTransform("y", 0, editing: false)
        case .bottom:
          model.setTransform("y", (1 - zoom) * H / 2, editing: false)
        }
      }

      HStack(spacing: 6) {
        Text("Flip / Crop")
          .font(.system(size: 11))
          .foregroundStyle(MacTheme.textSecondary)
          .frame(width: 76, alignment: .leading)
          .lineLimit(1)
          .minimumScaleFactor(0.85)
        compactTransformIconButton(icon: "arrow.left.and.right.righttriangle.left.righttriangle.right", help: "Mirror Horizontal", active: xf.mirror == true) {
          model.mirrorSelected()
        }
        compactTransformIconButton(icon: "rotate.right", help: "Rotate 90° Clockwise", active: false) {
          model.turnSelected()
        }
        let hasUserCrop: Bool = {
          if abs(p.tilt) > 0.01 { return true }
          guard let c = p.crop?.cg else { return false }
          guard p.frozen != nil,
                let whole = model.photoNaturalSize(atPiece: i),
                whole.width > 0, whole.height > 0 else { return true }
          let base = Framing.centred(whole, aspect: Double(model.doc.format.width) / Double(max(1, model.doc.format.height)))
          return abs(c.minX - base.minX) > 2 || abs(c.minY - base.minY) > 2
            || abs(c.width - base.width) > 2 || abs(c.height - base.height) > 2
        }()
        iconTogglePill("Crop", icon: "crop", active: hasUserCrop, action: actions.openCrop)
      }
    }

    inspectorSection("Blend", keyframeNav: true, reset: { model.setOpacity(1, editing: false) }) {
      inspectorSliderRow("Opacity",
                      value: Binding(get: { model.selectedOpacity }, set: { model.setOpacity($0, editing: true) }),
                      range: 0...1,
                      displayScale: 100,
                      formatted: "\(Int((model.selectedOpacity * 100).rounded()))%",
                      keyframeable: true,
                      onCommit: { model.setOpacity(model.selectedOpacity, editing: false) })
    }

    if !p.photo {
      inlineStabilizeSection()
      inlineMotionBlurSection()
      inlineAutoReframeSection(isOverlay: false)
    }

    inlineOwnEffectSection(owner: .clip(i))

    inspectorSection("Video Tools") {
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
        if Offered.effects { toolButton("Add Effect", icon: "sparkles", action: actions.openClipEffects) }
        if !p.photo {
          toolButton("Freeze", icon: "snowflake", action: actions.openFreeze)
          toolButton("Reverse", icon: "arrow.uturn.left", action: actions.openReverse)
        }
        toolButton("Replace…", icon: "arrow.triangle.2.circlepath", action: actions.openReplace)
        toolButton("Duplicate", icon: "plus.square.on.square") { model.duplicateSelected() }
        if let clip = model.store.clips.first(where: { $0.id == p.clip }),
           model.store.analysis(for: p.clip) != nil {
          toolButton("Clip Analysis", icon: "waveform.and.magnifyingglass") {
            analysisClip = clip
          }
        }
      }
    }
  }

  @ViewBuilder private func overlayVideoBasicControls(j: Int, o: TimelineCut.ClipOverlayItem) -> some View {
    if model.marqueeClipOverlays.count > 1 {
      HStack(spacing: 6) {
        Image(systemName: "square.on.square")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(MacTheme.accentText)
        Text("\(model.marqueeClipOverlays.count) overlays selected — Transform applies to all")
          .font(.system(size: 10.5, weight: .medium))
          .foregroundStyle(MacTheme.textPrimary)
        Spacer(minLength: 0)
      }
      .padding(.horizontal, 12).padding(.vertical, 6)
      .background(MacTheme.accent.opacity(0.12))
      Rectangle().fill(MacTheme.subtleLine).frame(height: 1)
    }

    inlineLayerTransformSection(
      layerID: TimelineEditorModel.clipOverlayID(j),
      sizeRange: 0.05...TimelineCut.largestZoom,
      sliderSizeRange: 0.1...2.5,
      sizeAsPercent: true,
      // (Scale reads 100% when the clip just fits the frame, whatever its shape)
      scaleReferenceSize: model.clipOverlayFitSize(j),
      extraTransformRow: {
        HStack(spacing: 6) {
          Text("Flip / Crop")
            .font(.system(size: 11))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 76, alignment: .leading)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
          compactTransformIconButton(icon: "arrow.left.and.right.righttriangle.left.righttriangle.right", help: "Mirror Horizontal", active: o.flipX == true) {
            model.mirrorClipOverlay()
          }
          compactTransformIconButton(icon: "rotate.right", help: "Rotate 90° Clockwise", active: false) {
            model.turnClipOverlay()
          }
          iconTogglePill("Crop", icon: "crop", active: o.crop != nil || abs(o.tilt) > 0.01, action: actions.openCrop)
        }
      }
    )

    let activeBlend = o.blend.flatMap(EditDocument.OverlayBlend.init(rawValue:))
    inspectorSection("Blend", keyframeNav: true, reset: {
      model.resetOverlayBlendAndOpacity()
    }) {
      HStack {
        Text("Mode")
          .font(.system(size: 11))
          .foregroundStyle(MacTheme.textSecondary)
          .frame(width: 62, alignment: .leading)
        Menu {
          Button {
            model.beginPanel("Blend")
            model.setClipOverlayBlend(nil)
            model.endPanel("Blend")
          } label: {
            if activeBlend == nil { Label("Normal", systemImage: "checkmark") } else { Text("Normal") }
          }
          ForEach(EditDocument.OverlayBlend.allCases, id: \.self) { mode in
            Button {
              model.beginPanel("Blend")
              model.setClipOverlayBlend(mode)
              model.endPanel("Blend")
            } label: {
              if activeBlend == mode { Label(mode.title, systemImage: "checkmark") } else { Text(mode.title) }
            }
          }
        } label: {
          dropdownLabel(activeBlend?.title ?? "Normal")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
      }

      inspectorSliderRow("Opacity",
                      value: Binding(get: { model.clipOverlayStrength }, set: { model.setClipOverlayOpacity($0, editing: true) }),
                      range: 0...1,
                      displayScale: 100,
                      formatted: "\(Int((model.clipOverlayStrength * 100).rounded()))%",
                      keyframeable: true,
                      onCommit: { model.setClipOverlayOpacity(model.clipOverlayStrength, editing: false) })

      inlineLayerOrderRow()
    }

    if !o.photo {
      inlineStabilizeSection()
      inlineMotionBlurSection()
      inlineAutoReframeSection(isOverlay: true)
    }

    inlineOwnEffectSection(owner: .overlay(o.tag.value))

    inspectorSection("Overlay Tools") {
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
        toolButton("Crop", icon: "crop", action: actions.openCrop)
        toolButton("Duplicate", icon: "plus.square.on.square") { model.duplicateClipOverlay() }
        if Offered.effects { toolButton("Add Effect", icon: "sparkles", action: actions.openClipEffects) }
        toolButton("Replace…", icon: "arrow.triangle.2.circlepath", action: actions.openReplace)
        if !o.photo {
          toolButton("Freeze", icon: "snowflake", action: actions.openFreeze)
          toolButton("Reverse", icon: "arrow.uturn.left", action: actions.openReverse)
        }
      }
    }
  }

  /// Inline collapsible Stabilize checkbox section inside Video › Basic.
  @ViewBuilder private func inlineStabilizeSection() -> some View {
    let level = model.qualityLevel("stabilize")
    let enabled = level > 0
    let busy = model.analysing != nil
    inspectorSection("Stabilize", toggle: Binding(
      get: { enabled },
      set: { on in
        guard model.analysing == nil else { return }
        Task { await model.setQuality("stabilize", on ? 2 : 0) }
      }
    ), reset: (enabled && !busy) ? {
      Task { await model.setQuality("stabilize", 0) }
    } : nil) {
      if let prog = model.analysing {
        VStack(alignment: .leading, spacing: 4) {
          ProgressView(value: prog)
            .tint(MacTheme.accent)
          Text("Analyzing motion… \(Int((prog * 100).rounded()))%")
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(MacTheme.textMuted)
        }
      } else if enabled {
        HStack(spacing: 5) {
          ForEach([(1, "Minimal"), (2, "Recommended"), (3, "Most stable")], id: \.0) { step, label in
            optionPill(label, active: level == step) {
              guard model.analysing == nil else { return }
              Task { await model.setQuality("stabilize", step) }
            }
          }
        }
      }
    }
    .disabled(busy)
  }

  @ViewBuilder private func inlineMotionBlurSection() -> some View {
    let mb = model.selectedMotionBlur
    let enabled = mb != nil
    let m = mb ?? .init()
    inspectorSection("Motion blur", toggle: Binding(
      get: { enabled },
      set: { on in
        if on {
          var fresh = EditDocument.MotionBlur()
          fresh.blur = 40
          fresh.blend = 40
          if model.selectedMotionBlurIsStill && !model.selectedHasKeyframedMove { fresh.angle = 0 }
          model.setMotionBlur(fresh, name: "Motion blur")
        } else {
          model.setMotionBlur(nil, name: "Motion blur off")
        }
      }
    ), reset: enabled ? { model.setMotionBlur(nil, name: "Reset motion blur") } : nil) {
      if enabled {
        inspectorSliderRow("Blur",
                        value: Binding(get: { m.blur ?? 0 }, set: { v in
                          var n = m; n.blur = v; model.setMotionBlur(n, name: "Blur", editing: true)
                        }),
                        range: 0...100,
                        formatted: "\(Int((m.blur ?? 0).rounded()))",
                        onCommit: {
                          var n = model.selectedMotionBlur ?? m
                          if n.blur == nil { n.blur = m.blur }
                          model.setMotionBlur(n, name: "Blur", editing: false)
                        })

        inspectorSliderRow("Blend",
                        value: Binding(get: { m.blend ?? 0 }, set: { v in
                          var n = m; n.blend = v; model.setMotionBlur(n, name: "Blend", editing: true)
                        }),
                        range: 0...100,
                        formatted: "\(Int((m.blend ?? 0).rounded()))",
                        onCommit: {
                          var n = model.selectedMotionBlur ?? m
                          if n.blend == nil { n.blend = m.blend }
                          model.setMotionBlur(n, name: "Blend", editing: false)
                        })

        HStack {
          Text("Streak").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 64, alignment: .leading)
          Menu {
            Button {
              var n = m; n.angle = nil; model.setMotionBlur(n, name: "Streak")
            } label: {
              if m.angle == nil { Label("Movement", systemImage: "checkmark") } else { Text("Movement") }
            }
            Button {
              var n = m; if n.angle == nil { n.angle = 0 }; model.setMotionBlur(n, name: "Streak")
            } label: {
              if m.angle != nil { Label("Angle", systemImage: "checkmark") } else { Text("Angle") }
            }
          } label: {
            dropdownLabel(m.angle == nil ? "Movement" : "Angle")
          }
          .menuStyle(.button).buttonStyle(.plain)
        }

        if m.angle != nil {
          inspectorSliderRow("Angle",
                          value: Binding(get: { m.angle ?? 0 }, set: { v in
                            var n = m; n.angle = v; model.setMotionBlur(n, name: "Angle", editing: true)
                          }),
                          range: -180...180,
                          formatted: "\(Int((m.angle ?? 0).rounded()))°",
                          onCommit: {
                            var n = model.selectedMotionBlur ?? m
                            if n.angle == nil { n.angle = m.angle ?? 0 }
                            model.setMotionBlur(n, name: "Angle", editing: false)
                          })
        }

        HStack {
          Text("Direction").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 64, alignment: .leading)
          Menu {
            ForEach(MotionBlurs.Direction.allCases, id: \.self) { d in
              Button {
                var n = m; n.direction = d.rawValue; model.setMotionBlur(n, name: "Direction")
              } label: {
                if MotionBlurs.direction(m) == d { Label(d.title, systemImage: "checkmark") } else { Text(d.title) }
              }
            }
          } label: {
            dropdownLabel(MotionBlurs.direction(m).title)
          }
          .menuStyle(.button).buttonStyle(.plain)
        }

        HStack {
          Text("Times").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 64, alignment: .leading)
          Menu {
            ForEach(MotionBlurs.times, id: \.self) { passes in
              Button {
                var n = m; n.times = passes; model.setMotionBlur(n, name: "Times")
              } label: {
                if MotionBlurs.passes(m) == passes { Label(MotionBlurs.timesTitle(passes), systemImage: "checkmark") } else { Text(MotionBlurs.timesTitle(passes)) }
              }
            }
          } label: {
            dropdownLabel(MotionBlurs.timesTitle(MotionBlurs.passes(m)))
          }
          .menuStyle(.button).buttonStyle(.plain)
        }
      }
    }
  }

  /// Inline Auto Reframe section inside Video › Basic (Main Clip & Video Overlay).
  @ViewBuilder private func inlineAutoReframeSection(isOverlay: Bool) -> some View {
    let reframed: Bool = {
      if isOverlay {
        return model.selectedClipOverlayReframed
      }
      return model.selected.flatMap { model.cut.pieces.indices.contains($0) ? model.cut.pieces[$0].reframe != nil : nil } ?? false
    }()
    let session = model.reframing?.isOverlay == isOverlay ? model.reframing : nil
    let isOpen = reframed || session != nil
    let activeShape: String = {
      if let s = session { return s.shape }
      guard reframed else { return AutoReframe.original }
      if isOverlay, let j = model.selectedClipOverlay, model.cut.clipOverlays.indices.contains(j), let crop = model.cut.clipOverlays[j].crop {
        let ratio = crop.w / max(1, crop.h)
        return AutoReframe.shapes.first { abs($0.aspect / max(0.0001, ratio) - 1) < 0.01 }?.name ?? ""
      }
      return AutoReframe.shape(width: model.cut.shape.width, height: model.cut.shape.height)?.name ?? ""
    }()
    let activeSpeed: Double = {
      if let s = session { return s.speed }
      if isOverlay, let j = model.selectedClipOverlay, model.cut.clipOverlays.indices.contains(j) {
        return model.cut.clipOverlays[j].reframe?.speed ?? AutoReframe.normal
      }
      if let i = model.selected, model.cut.pieces.indices.contains(i) {
        return model.cut.pieces[i].reframe?.speed ?? AutoReframe.normal
      }
      return AutoReframe.normal
    }()

    inspectorSection("Auto reframe", toggle: Binding(
      get: { isOpen },
      set: { on in
        if on {
          model.pause()
          model.openReframe()
        } else {
          if reframed {
            Task {
              if model.reframing == nil { model.openReframe() }
              model.reframing?.pick(AutoReframe.original)
              await model.closeReframe(apply: true)
            }
          } else {
            model.endReframe()
          }
        }
      }
    ), reset: isOpen ? {
      if reframed {
        Task {
          if model.reframing == nil { model.openReframe() }
          model.reframing?.pick(AutoReframe.original)
          await model.closeReframe(apply: true)
        }
      } else {
        model.endReframe()
      }
    } : nil) {
      if isOpen {
        VStack(alignment: .leading, spacing: 8) {
          Text("Ratio")
            .font(.system(size: 11))
            .foregroundStyle(MacTheme.textSecondary)

          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 5), spacing: 5) {
            optionPill("Orig", active: activeShape == AutoReframe.original) {
              if model.reframing == nil { model.pause(); model.openReframe() }
              model.reframing?.pick(AutoReframe.original)
            }
            ForEach(AutoReframe.shapes) { s in
              optionPill(s.name, active: activeShape == s.name) {
                if model.reframing == nil { model.pause(); model.openReframe() }
                model.reframing?.pick(s.name)
              }
            }
          }
          .disabled(session?.progress != nil)

          HStack(spacing: 5) {
            Text("Speed")
              .font(.system(size: 11))
              .foregroundStyle(MacTheme.textSecondary)
              .frame(width: 48, alignment: .leading)
            ForEach([(0.0, "Slow"), (0.5, "Normal"), (1.0, "Fast")], id: \.1) { val, title in
              let on = (title == "Slow" && activeSpeed < 0.25)
                || (title == "Normal" && activeSpeed >= 0.25 && activeSpeed <= 0.75)
                || (title == "Fast" && activeSpeed > 0.75)
              optionPill(title, active: on) {
                if model.reframing == nil { model.pause(); model.openReframe() }
                model.reframing?.setSpeed(val)
              }
            }
          }
          .disabled(session?.progress != nil)

          if let prog = session?.progress {
            HStack(spacing: 8) {
              ProgressView(value: prog)
                .tint(MacTheme.accent)
              Text("\(Int((prog * 100).rounded()))%")
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(MacTheme.textSecondary)
              Button { session?.stop() } label: {
                Image(systemName: "xmark.circle.fill")
                  .font(.system(size: 12))
                  .foregroundStyle(MacTheme.textMuted)
              }
              .buttonStyle(.plain)
            }
          } else if let s = session, s.result != nil {
            HStack(spacing: 6) {
              toolButton("Cancel", icon: "xmark") {
                model.endReframe()
              }
              toolButton("Apply Reframe", icon: "checkmark", accent: true) {
                Task { await model.closeReframe(apply: true) }
              }
            }
          }
        }
      }
    }
  }

  /// Inline controls for a clip-attached or overlay-attached CreatorEffect inside Video › Basic.
  @ViewBuilder private func inlineOwnEffectSection(owner: EffectOwner) -> some View {
    if let eff = model.ownEffect(of: owner) {
      let tpl = CreatorEffects.template(eff.kind)
      let effectTitle = tpl?.name ?? eff.kind
      inspectorSection("Clip Effect · \(effectTitle)", reset: tpl.map { template in
        {
          var r = eff
          r.options = template.defaults
          r.images = []
          model.change("Reset Effect", remake: false) { c in
            c.updateEffect(r)
            return true
          }
        }
      }) {
        if let tpl {
          EffectSettings(
            template: tpl,
            effect: Binding(
              get: { eff },
              set: { updated in
                model.change("Adjust", remake: false, joining: ownEffectJoinID) { c in
                  c.updateEffect(updated)
                  return true
                }
              }
            ),
            editing: $ownEffectFieldFocused,
            inline: true
          )
          .tint(MacTheme.accent)
        }
        HStack(spacing: 6) {
          if Offered.effects { toolButton("Change Effect", icon: "sparkles", action: actions.openClipEffects) }
          toolButton("Remove Effect", icon: "trash") {
            _ = model.pickOwnEffect(nil, on: owner)
          }
        }
      }
      .onChange(of: eff.id) { _, _ in
        ownEffectJoinID = Int.random(in: 1...Int.max)
      }
      .id(ownEffectScrollID)
    }
  }

  /// The clip effect's section in Video › Basic, by name, for scrolling to it.
  private var ownEffectScrollID: String { "ownEffect" }
  /// An effect just dropped on the clip (MacEditorState.revealOwnEffectControls): its section is brought to the top of
  /// Video › Basic, where it sits under Transform and Blend. A hop later, once the tab's rows are laid out.
  private func scrollToOwnEffect(_ proxy: ScrollViewProxy, appearing: Bool) {
    if appearing && !desktop.pendingOwnEffectReveal { return }
    desktop.pendingOwnEffectReveal = false
    let id = ownEffectScrollID
    DispatchQueue.main.async {
      withAnimation(.easeInOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .top) }
    }
  }

  // MARK: - Video › Remove BG (3-Checkbox Accordion: Auto Removal, Custom Removal, Chroma Key)

  @ViewBuilder private func inlineRemoveBGControls(photo: Bool, showsGrounds: Bool) -> some View {
    let look = model.selectedCutout
    let isCustom = Cutout.isCustom(look)
    let customChecked = isCustom || desktop.customRemovalActive
    let isAutoOn = look != nil && look?.off != true && !isCustom
    let activeClipID: String? = {
      if let j = model.selectedClipOverlay, model.cut.clipOverlays.indices.contains(j) {
        return model.cut.clipOverlays[j].clip
      }
      if let i = model.selected, model.cut.pieces.indices.contains(i) {
        return model.cut.pieces[i].clip
      }
      return nil
    }()

    // 1. Auto removal (checkbox-gated accordion with isolated flush-right inline Processing XX%)
    inspectorSection("Auto removal", toggle: Binding(
      get: { isAutoOn },
      set: { on in
        desktop.customRemovalActive = false
        model.setCutout(on: on)
      }
    ), trailingBadge: {
      if let clipID = activeClipID {
        MacInspectorRemoveBGStatusBadge(dir: model.store.dir, clip: clipID, forStroke: false, snapping: false)
      }
    }, reset: isAutoOn ? { model.setCutout(on: false) } : nil) {
      if isAutoOn {
        // Selectable Cutout Model (Fast / Balanced / High Quality) for video clips
        if !photo {
          let activeModel = desktop.cutoutModel
          HStack(spacing: 6) {
            Text("Model")
              .font(.system(size: 11))
              .foregroundStyle(MacTheme.textSecondary)
              .frame(width: 64, alignment: .leading)
            Menu {
              ForEach(MacCutoutModel.availableCases) { choice in
                Button {
                  if choice.isRemoteHD {
                    guard EditorHostRuntime.shared.requestAssetAccess(.remoteFeature, id: "cutout-hd", builtIn: false) else { return }
                  }
                  desktop.cutoutModel = choice
                  model.remakeCutoutForCurrentModel()
                } label: {
                  if activeModel == choice {
                    Label(choice.displayTitle, systemImage: "checkmark")
                  } else {
                    Text(choice.displayTitle)
                  }
                }
              }
            } label: {
              HStack(spacing: 4) {
                Text(activeModel.displayTitle)
                  .font(.system(size: 11, weight: .medium))
                  .foregroundStyle(MacTheme.textPrimary)
                  .lineLimit(1)
                Spacer(minLength: 2)
                Image(systemName: "chevron.up.chevron.down")
                  .font(.system(size: 9, weight: .semibold))
                  .foregroundStyle(MacTheme.textMuted)
              }
              .padding(.horizontal, 8)
              .frame(height: 24)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
              .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .help(activeModel.subtitle)
          }
        }

        inspectorSliderRow("Feather",
                        value: Binding(get: { look?.feather ?? 0 }, set: { model.setCutoutRefine(.feather($0), drag: 1) }),
                        range: 0...100,
                        formatted: "\(Int((look?.feather ?? 0).rounded()))",
                        onCommit: { model.setCutoutRefine(.feather(model.selectedCutout?.feather ?? 0), drag: nil) })
        inspectorSliderRow("Expand",
                        value: Binding(get: { look?.expand ?? 0 }, set: { model.setCutoutRefine(.expand($0), drag: 2) }),
                        range: -100...100,
                        formatted: "\(Int((look?.expand ?? 0).rounded()))",
                        onCommit: { model.setCutoutRefine(.expand(model.selectedCutout?.expand ?? 0), drag: nil) })
        Toggle("Invert cutout", isOn: Binding(get: { look?.invert == true }, set: { model.setCutoutRefine(.invert($0), drag: nil) }))
          .font(.system(size: 11.5))
          .foregroundStyle(MacTheme.textSecondary)
          .tint(MacTheme.accent)

        Toggle("Only people", isOn: Binding(get: { look?.subject == "person" }, set: { model.setPersonOnly($0) }))
          .font(.system(size: 11.5))
          .foregroundStyle(MacTheme.textSecondary)
          .tint(MacTheme.accent)

        if showsGrounds {
          let activeBG = look?.background
          let photoOn = look?.image != nil
          HStack(spacing: 6) {
            Text("Backdrop").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 76, alignment: .leading)
            ForEach(RemoveBGControls.grounds, id: \.value) { g in
              let isOn = !photoOn && activeBG == g.value
              Button { model.setCutoutBackground(g.value) } label: {
                ZStack {
                  if let col = g.color {
                    Circle().fill(col)
                  } else {
                    Circle().fill(MacTheme.controlBg).overlay { Image(systemName: "drop.halffull").font(.system(size: 9)).foregroundStyle(MacTheme.textPrimary) }
                  }
                }
                .frame(width: 20, height: 20)
                .overlay(Circle().strokeBorder(isOn ? MacTheme.accent : MacTheme.subtleLine, lineWidth: isOn ? 2 : 1))
              }
              .buttonStyle(.plain)
              .help(g.name)
            }
            Button { actions.pickCutoutBackgroundImage() } label: {
              ZStack {
                Circle().fill(photoOn ? MacTheme.accent.opacity(0.22) : MacTheme.controlBg)
                Image(systemName: "photo")
                  .font(.system(size: 9.5, weight: .semibold))
                  .foregroundStyle(photoOn ? MacTheme.accentText : MacTheme.textPrimary)
              }
              .frame(width: 20, height: 20)
              .overlay(Circle().strokeBorder(photoOn ? MacTheme.accent : MacTheme.subtleLine, lineWidth: photoOn ? 2 : 1))
            }
            .buttonStyle(.plain)
            .help("Custom photo backdrop…")
          }
        }
        // Indented collapsible [✓] Stroke directly inside Auto removal
        inlineCutoutStrokeSubsection()
        if let extraCutout = EditorHostRuntime.shared.extraCutoutInspectorButtons(model: model, desktop: desktop) {
          extraCutout
        }
      }
    }

    // 2. Custom removal (inline desktop brush tools + live Player canvas painting)
    inspectorSection("Custom removal", toggle: Binding(
      get: { customChecked },
      set: { on in
        if on {
          if isAutoOn { model.setCutout(on: false) }
          actions.openRemoveBGTab(.custom)
        } else {
          desktop.customRemovalActive = false
          if isCustom { model.setCutout(on: false) }
        }
      }
    ), trailingBadge: {
      if let clipID = activeClipID {
        MacInspectorRemoveBGStatusBadge(dir: model.store.dir, clip: clipID, forStroke: true, snapping: model.snapping > 0)
      }
    }, reset: (isCustom && (look?.strokes?.isEmpty == false)) ? { model.resetStrokes() } : nil) {
      if customChecked {
        let strokesCount = look?.strokes?.count ?? 0
        // 4 brush tool buttons (Smart brush, Brush, Smart eraser, Eraser)
        HStack(spacing: 5) {
          ForEach(CustomRemovalControls.Tool.allCases, id: \.self) { t in
            let on = desktop.customRemovalActive && desktop.customRemovalTool == t
            let shortTitle: String = {
              switch t {
              case .quick: return "Smart"
              case .brush: return "Brush"
              case .quickErase: return "Smart\neraser"
              case .erase: return "Eraser"
              }
            }()
            Button {
              desktop.customRemovalTool = t
              if !desktop.customRemovalActive {
                actions.openRemoveBGTab(.custom)
              }
            } label: {
              VStack(spacing: 3) {
                Image(systemName: t.icon)
                  .font(.system(size: 13, weight: .medium))
                  .foregroundStyle(on ? MacTheme.accentText : MacTheme.textPrimary)
                Text(shortTitle)
                  .font(.system(size: 8.5, weight: on ? .semibold : .regular))
                  .foregroundStyle(on ? MacTheme.accentText : MacTheme.textSecondary)
                  .multilineTextAlignment(.center)
                  .lineLimit(2)
                  .minimumScaleFactor(0.85)
              }
              .frame(maxWidth: .infinity)
              .frame(height: 46)
              .background(on ? MacTheme.accent.opacity(0.16) : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
              .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? MacTheme.accent : MacTheme.subtleLine, lineWidth: on ? 1.25 : 1))
            }
            .buttonStyle(.plain)
            .help(t.hint)
            .accessibilityIdentifier("mac.removeBG.tool.\(t.rawValue)")
          }
        }

        // Brush size slider (0–100 mapped to CustomRemovalControls.sizes 0.03...0.30)
        let sizeSpan = CustomRemovalControls.sizes.upperBound - CustomRemovalControls.sizes.lowerBound
        let sizePct = ((desktop.customRemovalBrushSize - CustomRemovalControls.sizes.lowerBound) / max(0.001, sizeSpan)) * 100
        inspectorSliderRow("Size",
                        value: Binding(
                          get: { min(100, max(0, sizePct)) },
                          set: { pct in
                            desktop.customRemovalBrushSize = CustomRemovalControls.sizes.lowerBound + (min(100, max(0, pct)) / 100.0) * sizeSpan
                          }
                        ),
                        range: 0...100,
                        formatted: "\(Int(min(100, max(0, sizePct)).rounded()))",
                        onCommit: {})

        // Live instruction / snapping / subject-tracking status (isolated observer so 30Hz ticks don't rebuild the inspector)
        let pendingApply = model.hasPendingCustomTracking
        MacCustomRemovalStatusRow(
          dir: model.store.dir,
          clip: activeClipID,
          snapping: model.snapping > 0,
          pendingApply: pendingApply,
          hint: desktop.customRemovalActive ? desktop.customRemovalTool.hint : "Select a brush tool to paint on the Player"
        )

        // Bottom actions: Clear strokes, Show/Hide red tint overlay, Apply (starts clip tracking & exits brush cursor mode)
        HStack(spacing: 6) {
          Button {
            model.resetStrokes()
          } label: {
            Label("Clear", systemImage: "arrow.counterclockwise")
              .font(.system(size: 10.5, weight: .medium))
              .foregroundStyle(strokesCount > 0 ? MacTheme.textPrimary : MacTheme.textMuted)
              .padding(.horizontal, 8).frame(height: 24)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
          }
          .buttonStyle(.plain)
          .disabled(strokesCount == 0)
          .help("Clear custom removal strokes")

          Button {
            desktop.customRemovalTintShown.toggle()
          } label: {
            Image(systemName: desktop.customRemovalTintShown ? "eye" : "eye.slash")
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(desktop.customRemovalTintShown ? MacTheme.accentText : MacTheme.textMuted)
              .frame(width: 26, height: 24)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
          }
          .buttonStyle(.plain)
          .help(desktop.customRemovalTintShown ? "Hide kept-area outline & tint" : "Show kept-area outline & tint")

          Spacer(minLength: 4)

          let showApply = desktop.customRemovalActive || pendingApply
          Button {
            if showApply {
              let hadStrokes = strokesCount > 0
              desktop.customRemovalActive = false
              Task {
                if model.snapping > 0 { await model.settleSnaps() }
                let started = model.applyCustomRemovalTracking()
                if started {
                  model.show("Following your brush…", for: 1.5)
                } else {
                  model.show(hadStrokes ? "Custom removal applied" : "Custom brush closed", for: 1.3)
                }
              }
            } else {
              actions.openRemoveBGTab(.custom)
            }
          } label: {
            Text(desktop.customRemovalActive ? "Apply" : (pendingApply ? "Apply & track" : "Edit brush"))
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(showApply ? MacTheme.accentForeground : MacTheme.textPrimary)
              .padding(.horizontal, 12).frame(height: 24)
              .background(showApply ? MacTheme.accent : MacTheme.buttonBg, in: RoundedRectangle(cornerRadius: 5))
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("mac.removeBG.applyCustom")
        }

        if isCustom {
          inlineCutoutStrokeSubsection()
        }
      }
    }

    // 3. Chroma key (cleanly collapsed when unchecked)
    let chroma = model.selectedChroma
    inspectorSection("Chroma key", toggle: Binding(
      get: { chroma != nil },
      set: { on in
        if on {
          model.setChromaColor("#00b140", editing: false)
        } else {
          model.resetChroma()
        }
      }
    ), reset: chroma != nil ? { model.resetChroma() } : nil) {
      if let chroma {
        MacColorPaletteRow(
          label: "Key color",
          currentHex: chroma.color,
          eyedrop: actions.eyedrop,
          onLivePick: { hex in model.setChromaColor(hex, editing: true) },
          onCommitLive: { hex in model.setChromaColor(hex, editing: false) },
          onPick: { hex in model.setChromaColor(hex, editing: false) }
        )
        inspectorSliderRow("Strength",
                        value: Binding(get: { chroma.intensity }, set: { model.setChromaValue("intensity", $0, editing: true) }),
                        range: 0...100,
                        formatted: "\(Int(chroma.intensity.rounded()))",
                        onCommit: { model.setChromaValue("intensity", model.selectedChroma?.intensity ?? 0, editing: false) })
        inspectorSliderRow("Shadow",
                        value: Binding(get: { chroma.shadow ?? 0 }, set: { model.setChromaValue("shadow", $0, editing: true) }),
                        range: 0...100,
                        formatted: "\(Int((chroma.shadow ?? 0).rounded()))",
                        onCommit: { model.setChromaValue("shadow", model.selectedChroma?.shadow ?? 0, editing: false) })
        inspectorSliderRow("Feather",
                        value: Binding(get: { chroma.feather ?? 0 }, set: { model.setChromaValue("feather", $0, editing: true) }),
                        range: 0...100,
                        formatted: "\(Int((chroma.feather ?? 0).rounded()))",
                        onCommit: { model.setChromaValue("feather", model.selectedChroma?.feather ?? 0, editing: false) })
      }
    }
  }

  /// Indented collapsible Stroke subsection directly beneath Auto removal or Custom removal.
  @ViewBuilder private func inlineCutoutStrokeSubsection() -> some View {
    let curOutline = model.selectedOutline
    let curStyle = curOutline.flatMap { CutoutOutline.Style(rawValue: $0.style) }
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 5) {
        Button {
          if curStyle != nil {
            model.setOutline(nil, name: "Stroke")
          } else {
            model.setOutline(EditDocument.Outline(style: CutoutOutline.Style.solid.rawValue), name: "Stroke")
          }
        } label: {
          HStack(spacing: 5) {
            Image(systemName: curStyle != nil ? "checkmark.square.fill" : "square")
              .font(.system(size: 12))
              .foregroundStyle(curStyle != nil ? MacTheme.accentText : MacTheme.textMuted)
            Text("Stroke")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(MacTheme.textPrimary)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        Spacer(minLength: 4)
        if curStyle != nil {
          Button { model.setOutline(nil, name: "Reset Stroke") } label: {
            Image(systemName: "arrow.counterclockwise")
              .font(.system(size: 10, weight: .medium))
              .foregroundStyle(MacTheme.textMuted)
              .frame(width: 18, height: 18)
          }
          .buttonStyle(.plain)
          .help("Reset Stroke")
        }
      }

      if let activeStyle = curStyle {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 5) {
            ForEach(CutoutOutline.Style.allCases, id: \.self) { s in
              optionPill(s.title, active: activeStyle == s) {
                model.setOutline(EditDocument.Outline(style: s.rawValue), name: "Stroke")
              }
            }
          }
        }

        if activeStyle.hasColor {
          let curHex = curOutline?.color ?? activeStyle.standardColor ?? "#ffffff"
          MacColorPaletteRow(
            label: "Color",
            currentHex: curHex,
            eyedrop: actions.eyedrop,
            onPick: { hex in
              guard var next = model.selectedOutline else { return }
              next.color = hex.lowercased()
              model.setOutline(next, name: "Stroke color")
            }
          )
        }

        ForEach(activeStyle.sliders, id: \.self) { sl in
          let val = curOutline.map { CutoutOutline.value($0, sl) } ?? activeStyle.standard(sl)
          inspectorSliderRow(
            sl.title,
            value: Binding(
              get: { val },
              set: { v in
                guard var next = model.selectedOutline else { return }
                let dragID: Int = {
                  if let d = cutoutStrokeDrag, d.slider == sl { return d.id }
                  let fresh = Int.random(in: 1...Int.max)
                  cutoutStrokeDrag = (sl, fresh)
                  return fresh
                }()
                next[keyPath: sl.keyPath] = v.rounded()
                model.setOutline(next, name: sl.title, drag: dragID)
              }
            ),
            range: 0...100,
            formatted: "\(Int(val.rounded()))",
            onCommit: { cutoutStrokeDrag = nil }
          )
        }
      }
    }
    .padding(.leading, 14)
    .padding(.top, 2)
  }


  @ViewBuilder private func inlineMaskControls() -> some View {
    let mask = model.selectedMask
    let activeKind = ShapeMasks.kind(mask)
    let aspect = model.selectedPictureAspect

    inspectorSection("Mask Shape", reset: mask != nil ? { model.setMask(nil, name: "Mask: None") } : nil) {
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
        maskTile(kind: nil, active: activeKind == nil) {
          model.setMask(nil, name: "Mask: None")
        }
        ForEach(ShapeMasks.Kind.tiles(showing: activeKind), id: \.self) { k in
          maskTile(kind: k, active: activeKind == k) {
            model.setMask(ShapeMasks.made(k, aspect: aspect, from: mask), name: "Mask: \(k.title)")
          }
        }
      }
    }

    if let mask, let g = ShapeMasks.geometry(mask, aspect: aspect) {
      inspectorSection("Mask Parameters", keyframeNav: true, reset: {
        let fresh = ShapeMasks.made(g.kind, aspect: aspect)
        model.setMask(ShapeMasks.with(fresh, aspect: aspect) { $0.invert = g.invert }, name: "Reset mask", absoluteTurn: true)
      }) {
        Toggle("Invert mask", isOn: Binding(get: { g.invert }, set: { inv in
          model.setMask(ShapeMasks.with(mask, aspect: aspect) { $0.invert = inv }, name: "Invert mask")
        }))
        .font(.system(size: 11.5))
        .foregroundStyle(MacTheme.textSecondary)
        .tint(MacTheme.accent)

        if g.kind == .text {
          HStack(spacing: 6) {
            Text("Words").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 44, alignment: .leading)
            TextField("Mask text", text: Binding(
              get: { mask.text ?? ShapeMasks.firstText },
              set: { next in
                var m = mask
                m.text = next
                model.setMask(ShapeMasks.tidy(m) ?? m, name: "Mask text")
              }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(MacTheme.textPrimary)
            .padding(.horizontal, 8).frame(height: 26)
            .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 5))
          }
          HStack(spacing: 6) {
            Text("Font").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 44, alignment: .leading)
            Menu {
              ForEach(Graphics.textFonts, id: \.name) { f in
                Button {
                  var m = mask
                  m.font = f.name == Graphics.textFonts[0].name ? nil : f.name
                  model.setMask(ShapeMasks.tidy(m) ?? m, name: "Mask font")
                } label: {
                  if (mask.font ?? Graphics.textFonts[0].name) == f.name { Label(f.name, systemImage: "checkmark") } else { Text(f.name) }
                }
              }
            } label: {
              dropdownLabel(mask.font ?? Graphics.textFonts[0].name)
            }
            .menuStyle(.button).buttonStyle(.plain)
          }
        }

        if g.kind == .pen {
          let pts = g.points ?? []
          HStack(spacing: 6) {
            Text(!g.closed
                 ? (pts.isEmpty ? ("Click canvas to add points") : "\(pts.count) pt\(pts.count == 1 ? "" : "s") · \(pts.count >= 3 ? "Ready to close" : "Add \(3 - pts.count) more")")
                 : "Closed (\(pts.count) points)")
              .font(.system(size: 10.5))
              .foregroundStyle(MacTheme.textMuted)
            Spacer()
            toolButton("Undo", icon: "arrow.uturn.backward") {
              model.setMask(ShapeMasks.undonePenPoint(mask), name: "Undo mask point")
            }
            .disabled(pts.isEmpty)
            if !g.closed {
              toolButton("Close", icon: "checkmark.circle") {
                model.setMask(ShapeMasks.closedPen(mask), name: "Close mask")
              }
              .disabled(pts.count < 3)
            } else {
              toolButton("Redraw", icon: "trash") {
                var cleared = ShapeMasks.made(.pen, aspect: aspect)
                cleared.invert = g.invert
                cleared.feather = g.feather
                cleared.expand = g.expand
                model.setMask(cleared, name: "Clear mask points")
              }
            }
          }
        }

        InspectorDualScrubRow(
          label: "Position",
          xValue: Binding(
            get: { g.x * 2000 },
            set: { v in model.setMask(ShapeMasks.with(mask, aspect: aspect) { $0.x = v / 2000 }, name: "Move mask", editing: true) }
          ),
          yValue: Binding(
            get: { -g.y * 2000 },
            set: { v in model.setMask(ShapeMasks.with(mask, aspect: aspect) { $0.y = -v / 2000 }, name: "Move mask", editing: true) }
          ),
          xRange: ShapeMasks.positionRange,
          yRange: ShapeMasks.positionRange,
          xFormatted: "\(Int((g.x * 2000).rounded()))",
          yFormatted: "\(Int((-g.y * 2000).rounded()))",
          keyframeModel: model,
          onCommitX: {
            if let cur = model.selectedMask, let cg = ShapeMasks.geometry(cur, aspect: aspect) {
              model.setMask(ShapeMasks.with(cur, aspect: aspect) { $0.x = cg.x }, name: "Move mask", editing: false)
            }
          },
          onCommitY: {
            if let cur = model.selectedMask, let cg = ShapeMasks.geometry(cur, aspect: aspect) {
              model.setMask(ShapeMasks.with(cur, aspect: aspect) { $0.y = cg.y }, name: "Move mask", editing: false)
            }
          }
        )

        if g.kind.tabs.contains(.size) {
          inspectorSliderRow("Width",
                          value: Binding(get: { g.w * 1000 }, set: { v in
                            model.setMask(ShapeMasks.with(mask, aspect: aspect) { $0.w = v / 1000 }, name: "Resize mask", editing: true)
                          }),
                          range: ShapeMasks.sizeRange,
                          formatted: "\(Int((g.w * 1000).rounded()))",
                          keyframeable: true,
                          onCommit: {
                            if let cur = model.selectedMask, let cg = ShapeMasks.geometry(cur, aspect: aspect) {
                              model.setMask(ShapeMasks.with(cur, aspect: aspect) { $0.w = cg.w }, name: "Resize mask", editing: false)
                            }
                          })
          inspectorSliderRow("Height",
                          value: Binding(get: { g.h * 1000 }, set: { v in
                            model.setMask(ShapeMasks.with(mask, aspect: aspect) { $0.h = v / 1000 }, name: "Resize mask", editing: true)
                          }),
                          range: ShapeMasks.sizeRange,
                          formatted: "\(Int((g.h * 1000).rounded()))",
                          keyframeable: true,
                          onCommit: {
                            if let cur = model.selectedMask, let cg = ShapeMasks.geometry(cur, aspect: aspect) {
                              model.setMask(ShapeMasks.with(cur, aspect: aspect) { $0.h = cg.h }, name: "Resize mask", editing: false)
                            }
                          })
        }

        inspectorSliderRow("Rotate",
                        value: Binding(get: { g.rotate }, set: { v in
                          model.setMask(ShapeMasks.with(mask, aspect: aspect) { $0.rotate = v }, name: "Rotate mask", editing: true)
                        }),
                        range: ShapeMasks.rotateRange,
                        formatted: "\(Int(g.rotate.rounded()))°",
                        keyframeable: true,
                        onCommit: {
                          if let cur = model.selectedMask, let cg = ShapeMasks.geometry(cur, aspect: aspect) {
                            model.setMask(ShapeMasks.with(cur, aspect: aspect) { $0.rotate = cg.rotate }, name: "Rotate mask", editing: false)
                          }
                        })

        HStack(spacing: 4) {
          ForEach([0.0, 90.0, -90.0, 180.0], id: \.self) { deg in
            optionPill("\(Int(deg))°", active: abs(g.rotate - deg) < 1.0) {
              model.setMask(ShapeMasks.with(mask, aspect: aspect) { $0.rotate = deg }, name: "Rotate mask", editing: false)
            }
          }
        }

        inspectorSliderRow("Feather",
                        value: Binding(get: { g.feather }, set: { v in
                          model.setMask(ShapeMasks.with(mask, aspect: aspect) { $0.feather = v }, name: "Feather mask", editing: true)
                        }),
                        range: 0...100,
                        formatted: "\(Int(g.feather.rounded()))",
                        keyframeable: true,
                        onCommit: {
                          if let cur = model.selectedMask, let cg = ShapeMasks.geometry(cur, aspect: aspect) {
                            model.setMask(ShapeMasks.with(cur, aspect: aspect) { $0.feather = cg.feather }, name: "Feather mask", editing: false)
                          }
                        })

        if g.kind.tabs.contains(.corners) {
          inspectorSliderRow("Corners",
                          value: Binding(get: { g.corners }, set: { v in
                            model.setMask(ShapeMasks.with(mask, aspect: aspect) { $0.corners = v }, name: "Round corners", editing: true)
                          }),
                          range: 0...100,
                          formatted: "\(Int(g.corners.rounded()))",
                          keyframeable: true,
                          onCommit: {
                            if let cur = model.selectedMask, let cg = ShapeMasks.geometry(cur, aspect: aspect) {
                              model.setMask(ShapeMasks.with(cur, aspect: aspect) { $0.corners = cg.corners }, name: "Round corners", editing: false)
                            }
                          })
        }

        if g.kind.tabs.contains(.expand) {
          inspectorSliderRow("Expansion",
                          value: Binding(get: { g.expand }, set: { v in
                            model.setMask(ShapeMasks.with(mask, aspect: aspect) { $0.expand = v }, name: "Expand mask", editing: true)
                          }),
                          range: ShapeMasks.expandRange,
                          formatted: "\(Int(g.expand.rounded()))",
                          keyframeable: true,
                          onCommit: {
                            if let cur = model.selectedMask, let cg = ShapeMasks.geometry(cur, aspect: aspect) {
                              model.setMask(ShapeMasks.with(cur, aspect: aspect) { $0.expand = cg.expand }, name: "Expand mask", editing: false)
                            }
                          })
        }
      }
    }
  }

  private func maskTile(kind: ShapeMasks.Kind?, active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 4) {
        ZStack {
          RoundedRectangle(cornerRadius: 6)
            .fill(MacTheme.windowBg)
            .frame(height: 38)
          MaskTileIcon(kind: kind)
            .stroke(active ? MacTheme.accent : MacTheme.textSecondary, lineWidth: 1.4)
            .frame(width: 20, height: 20)
        }
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(active ? MacTheme.accent : Color.white.opacity(0.06), lineWidth: active ? 1.5 : 1))
        Text(kind?.title ?? "None")
          .font(.system(size: 9.5, weight: active ? .semibold : .regular))
          .foregroundStyle(active ? MacTheme.accentText : MacTheme.textSecondary)
          .lineLimit(1)
      }
    }
    .buttonStyle(.plain)
  }

  // MARK: - Video › Canvas (Background Inline)

  @ViewBuilder private func inlineCanvasControls() -> some View {
    let g = model.selectedGround
    let bgVal = g?.background ?? ""
    inspectorSection("Canvas Background", reset: g != nil ? { model.setGround(nil) } : nil) {
      HStack(spacing: 6) {
        optionPill("None", active: g == nil) { model.setGround(nil) }
        optionPill("Blur", active: bgVal == "blur") { model.setGroundBlur(2) }
        optionPill("Color", active: bgVal.hasPrefix("#")) { model.setGroundColor("#1a1a1a", editing: false) }
      }

      if bgVal == "blur" {
        HStack(spacing: 6) {
          Text("Blur").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 40, alignment: .leading)
          ForEach(1...4, id: \.self) { level in
            optionPill("\(level)", active: (g?.blur ?? 2) == level) { model.setGroundBlur(level) }
          }
        }
      }

      if bgVal.hasPrefix("#") {
        MacColorPaletteRow(
          label: "Color",
          currentHex: bgVal,
          eyedrop: actions.eyedrop,
          onLivePick: { hex in model.setGroundColor(hex, editing: true) },
          onCommitLive: { hex in model.setGroundColor(hex, editing: false) },
          onPick: { hex in model.setGroundColor(hex, editing: false) }
        )
      }

      HStack(spacing: 6) {
        toolButton("Apply to all", icon: "square.stack.3d.up") { model.applyGroundToAll() }
        toolButton("Photo Backdrop…", icon: "photo") { actions.openPanel(.ground) }
      }
    }
  }

  // MARK: - Audio › Basic & Voice Changer

  private static func formatVolumeDb(_ v: Double) -> String {
    guard v > 0.001 else { return "-∞ dB" }
    let db = 20.0 * log10(v)
    return abs(db) < 0.05 ? "0.0 dB" : String(format: "%+.1f dB", db)
  }

  private static func volumeToDb(_ v: Double) -> Double {
    guard v > 0.001 else { return -60.0 }
    return min(20.0, max(-60.0, 20.0 * log10(v)))
  }

  private static func dbToVolume(_ db: Double) -> Double {
    guard db > -59.5 else { return 0.0 }
    return pow(10.0, min(20.0, db) / 20.0)
  }

  @ViewBuilder private func clipAudioBasicControls(i: Int, p: TimelineCut.Piece) -> some View {
    if p.photo {
      emptyHint("Photos don't have an audio track.")
    } else {
      let vol = p.keyframes.isEmpty ? model.cut.volume(i) : model.cut.volume(i, at: model.time)
      let enhanceVal = model.cut.pieceEnhance(i)

      inspectorSection("Volume", keyframeNav: true, reset: {
        model.beginPanel("Volume"); model.setVolume(1); model.endPanel("Volume")
      }) {
        inspectorSliderRow("Volume",
                        value: Binding(get: { Self.volumeToDb(vol) }, set: { model.setVolume(Self.dbToVolume($0)) }),
                        range: -60...20,
                        formatted: Self.formatVolumeDb(vol),
                        keyframeable: true,
                        onStart: { model.beginPanel("Volume") },
                        onCommit: { model.endPanel("Volume") })
        HStack(spacing: 6) {
          toolButton(vol == 0 ? "Unmute Clip" : "Mute Clip", icon: vol == 0 ? "speaker.wave.2" : "speaker.slash") {
            model.toggleMuteSelected()
          }
          toolButton("Extract Audio", icon: "waveform.path.badge.plus") {
            model.extractSelectedAudio()
          }
        }
        HStack(spacing: 5) {
          Text("Audio fade")
            .font(.system(size: 11))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 76, alignment: .leading)
          optionPill("In 0.5s", active: false) { model.applyClipAudioFade(fadeIn: 0.5, isOverlay: false) }
          optionPill("In 1s", active: false) { model.applyClipAudioFade(fadeIn: 1.0, isOverlay: false) }
          optionPill("Out 0.5s", active: false) { model.applyClipAudioFade(fadeOut: 0.5, isOverlay: false) }
          optionPill("Out 1s", active: false) { model.applyClipAudioFade(fadeOut: 1.0, isOverlay: false) }
        }
      }

      inlineNormalizeLoudnessSection()

      inspectorSection("Audio EQ", reset: p.voiceFilter != nil ? { model.setAudioEffect(nil) } : nil) {
        MacAudioEQCard(
          activeVoiceFilterID: p.voiceFilter,
          onSelectFilter: { model.setAudioEffect($0) },
          onAddVolumeAutomationPoint: { model.toggleKeyframeRow("Volume") }
        )
      }

      inspectorSection("Audio Cleanup") {
        Toggle("Noise reduction", isOn: Binding(get: { model.reducesNoise }, set: { model.setReduceNoise($0) }))
          .font(.system(size: 11.5)).foregroundStyle(MacTheme.textSecondary).tint(MacTheme.accentText)

        Toggle("Enhance voice", isOn: Binding(get: { enhanceVal != nil }, set: { model.setEnhanceVoice($0) }))
          .font(.system(size: 11.5)).foregroundStyle(MacTheme.textSecondary).tint(MacTheme.accentText)

        if let s = enhanceVal {
          inspectorSliderRow("Strength",
                          value: Binding(get: { s }, set: { model.setNoiseCleanup($0, editing: true) }),
                          range: 0...1,
                          displayScale: 100,
                          formatted: "\(Int((s * 100).rounded()))%",
                          onCommit: { model.setNoiseCleanup(model.cut.pieceEnhance(i) ?? s, editing: false) })
        }
      }

      inlineVoiceIsolationSection(trackIndex: nil)
      inlineAudioChannelsSection(current: p.channelMode) { mode in
        model.setChannelMode(mode)
      }
      inlineBeatMarkersSection(beatMarks: p.beatMarks)
    }
  }

  @ViewBuilder private func overlayAudioBasicControls(j: Int, o: TimelineCut.ClipOverlayItem, batchCount: Int = 1) -> some View {
    if o.photo {
      emptyHint("Photo overlays don't have an audio track.")
    } else {
      let vol = o.keyframes.isEmpty ? model.cut.clipOverlayVolume(j) : (Keyframes.volumeDb(o.keyframes, at: model.cut.clipOverlayKeyframeTime(j, at: model.time)).map(Self.dbToVolume) ?? model.cut.clipOverlayVolume(j))
      let enhanceVal = model.cut.clipOverlayEnhance(j)
      inspectorSection("Volume", keyframeNav: batchCount == 1, reset: {
        model.beginPanel("Volume"); model.setClipOverlayVolume(1); model.endPanel("Volume")
      }) {
        inspectorSliderRow("Volume",
                        value: Binding(get: { Self.volumeToDb(vol) }, set: { model.setClipOverlayVolume(Self.dbToVolume($0)) }),
                        range: -60...20,
                        formatted: Self.formatVolumeDb(vol),
                        keyframeable: batchCount == 1,
                        onStart: { model.beginPanel("Volume") },
                        onCommit: { model.endPanel("Volume") })
        HStack(spacing: 6) {
          toolButton(vol == 0 ? "Unmute Overlay" : "Mute Overlay", icon: vol == 0 ? "speaker.wave.2" : "speaker.slash") {
            model.beginPanel("Volume")
            model.setClipOverlayVolume(vol == 0 ? 1 : 0)
            model.endPanel("Volume")
          }
          if batchCount == 1 {
            toolButton("Extract Audio", icon: "waveform.path.badge.plus") {
              model.extractSelectedOverlayAudio()
            }
          }
        }
        if batchCount == 1 {
          HStack(spacing: 5) {
            Text("Audio fade")
              .font(.system(size: 11))
              .foregroundStyle(MacTheme.textSecondary)
              .frame(width: 76, alignment: .leading)
            optionPill("In 0.5s", active: false) { model.applyClipAudioFade(fadeIn: 0.5, isOverlay: true) }
            optionPill("In 1s", active: false) { model.applyClipAudioFade(fadeIn: 1.0, isOverlay: true) }
            optionPill("Out 0.5s", active: false) { model.applyClipAudioFade(fadeOut: 0.5, isOverlay: true) }
            optionPill("Out 1s", active: false) { model.applyClipAudioFade(fadeOut: 1.0, isOverlay: true) }
          }
        }
      }
      inlineNormalizeLoudnessSection(batchCount: batchCount)
      if batchCount == 1 {
        inspectorSection("Audio EQ", reset: o.voiceFilter != nil ? { model.setAudioEffect(nil) } : nil) {
          MacAudioEQCard(
            activeVoiceFilterID: o.voiceFilter,
            onSelectFilter: { model.setAudioEffect($0) },
            onAddVolumeAutomationPoint: { model.toggleKeyframeRow("Volume") }
          )
        }
      }
      inspectorSection("Audio Cleanup") {
        Toggle("Noise reduction", isOn: Binding(get: { model.reducesNoise }, set: { model.setReduceNoise($0) }))
          .font(.system(size: 11.5)).foregroundStyle(MacTheme.textSecondary).tint(MacTheme.accentText)
        Toggle("Enhance voice", isOn: Binding(get: { enhanceVal != nil }, set: { model.setEnhanceVoice($0) }))
          .font(.system(size: 11.5)).foregroundStyle(MacTheme.textSecondary).tint(MacTheme.accentText)
        if let s = enhanceVal {
          inspectorSliderRow("Strength",
                          value: Binding(get: { s }, set: { model.setNoiseCleanup($0, editing: true) }),
                          range: 0...1,
                          displayScale: 100,
                          formatted: "\(Int((s * 100).rounded()))%",
                          onCommit: { model.setNoiseCleanup(model.cut.clipOverlayEnhance(j) ?? s, editing: false) })
        }
      }
      inlineVoiceIsolationSection(trackIndex: nil)
      inlineAudioChannelsSection(current: o.channelMode) { mode in
        model.setChannelMode(mode)
      }
      if model.cut.clipOverlayTakesBeats(j) {
        inlineBeatMarkersSection(beatMarks: o.beatMarks)
      }
    }
  }

  /// Inline Audio Channels routing (`Fill right with left`, `Fill left with right`: the two that change what's heard)
  @ViewBuilder private func inlineAudioChannelsSection(
    current: EditDocument.AudioChannelMode?,
    onChange: @escaping (EditDocument.AudioChannelMode?) -> Void
  ) -> some View {
    inspectorSection("Channels", reset: current != nil ? { onChange(nil) } : nil) {
      Toggle("Channel routing", isOn: Binding(
        get: { current != nil },
        set: { on in onChange(on ? (current ?? .fillRightWithLeft) : nil) }
      ))
      .font(.system(size: 11.5))
      .foregroundStyle(MacTheme.textSecondary)
      .tint(MacTheme.accent)

      if let mode = current {
        Menu {
          ForEach(EditDocument.AudioChannelMode.offered) { opt in
            Button {
              onChange(opt)
            } label: {
              HStack {
                Text(opt.title)
                if opt == mode { Image(systemName: "checkmark") }
              }
            }
          }
          Divider()
          Button("None") { onChange(nil) }
        } label: {
          HStack(spacing: 6) {
            Text(mode.title)
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(MacTheme.textPrimary)
              .lineLimit(1)
            Spacer(minLength: 4)
            Image(systemName: "chevron.up.chevron.down")
              .font(.system(size: 9, weight: .semibold))
              .foregroundStyle(MacTheme.textMuted)
          }
          .padding(.horizontal, 9)
          .frame(height: 26)
          .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
          .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(MacTheme.accent.opacity(0.45), lineWidth: 1))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
      }
    }
  }

  /// Inline Normalize Loudness control (-14 / -16 / -23 LUFS BS.1770 integrated measurement).
  @ViewBuilder private func inlineNormalizeLoudnessSection(batchCount: Int = 1) -> some View {
    inspectorSection("Normalize Loudness") {
      let normalized = model.selectionNormalized
      Toggle("Loudness normalization", isOn: Binding(get: { normalized }, set: { on in
        if !on { model.normalizeOff(); return }
        guard !normalizingLoudness else { return }
        normalizingLoudness = true
        Task {
          await model.normalizeSelectedLoudness(targetLUFS: desktop.targetLoudnessLUFS)
          normalizingLoudness = false
        }
      }))
      .font(.system(size: 11.5)).foregroundStyle(MacTheme.textSecondary).tint(MacTheme.accentText)
      .disabled(normalizingLoudness)
      .accessibilityIdentifier("normalizeLoudnessToggle")
      if normalized {
        Text("Normalized to target loudness. Volume trims on top of it.")
          .font(.system(size: 10.5)).foregroundStyle(MacTheme.textSecondary)
      }
      HStack(spacing: 4) {
        ForEach([(-14.0, "-14 LUFS"), (-16.0, "-16 LUFS"), (-23.0, "-23 LUFS")], id: \.0) { target, label in
          optionPill(label, active: abs(desktop.targetLoudnessLUFS - target) < 0.1) {
            desktop.targetLoudnessLUFS = target
            if normalized, !normalizingLoudness {
              normalizingLoudness = true
              Task {
                await model.normalizeSelectedLoudness(targetLUFS: target)
                normalizingLoudness = false
              }
            }
          }
        }
      }
      if !normalized || batchCount > 1 {
        Button {
          guard !normalizingLoudness else { return }
          normalizingLoudness = true
          Task {
            await model.normalizeSelectedLoudness(targetLUFS: desktop.targetLoudnessLUFS)
            normalizingLoudness = false
          }
        } label: {
          HStack(spacing: 6) {
            if normalizingLoudness {
              ProgressView().controlSize(.mini).tint(MacTheme.accentForeground)
            } else {
              Image(systemName: "waveform.path.ecg").font(.system(size: 11, weight: .semibold))
            }
            let scopeLabel = batchCount > 1 ? "Normalize \(batchCount) clips to \(Int(desktop.targetLoudnessLUFS)) LUFS" : "Normalize to \(Int(desktop.targetLoudnessLUFS)) LUFS"
            Text(normalizingLoudness ? "Measuring Loudness…" : scopeLabel)
              .font(.system(size: 11, weight: .semibold))
          }
          .foregroundStyle(MacTheme.accentForeground)
          .frame(maxWidth: .infinity).frame(height: 28)
          .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .disabled(normalizingLoudness)
        .opacity(normalizingLoudness ? 0.65 : 1)
      }
    }
  }

  /// Inline Voice Isolation 3-option pills (None | Keep Voice | Remove Voice).
  @ViewBuilder private func inlineVoiceIsolationSection(trackIndex: Int?) -> some View {
    let current = trackIndex.map(model.cut.trackIsolation) ?? model.isolation
    let apply: (TimelineCut.Isolation) -> Void = { choice in
      if trackIndex != nil {
        model.setTrackIsolation(choice)
      } else {
        model.setIsolation(choice)
      }
    }
    inspectorSection("Voice Isolation", reset: current != .none ? { apply(.none) } : nil) {
      HStack(spacing: 5) {
        optionPill("None", active: current == .none) { apply(.none) }
        optionPill("Keep Voice", active: current == .keep) { apply(.keep) }
        optionPill("Remove Voice", active: current == .remove) { apply(.remove) }
      }
    }
  }

  /// Inline Beat Markers controls (+ Add / − Delete Beat at Playhead, Auto-detect toggle, and Density slider).
  @ViewBuilder private func inlineBeatMarkersSection(beatMarks: BeatMarks?) -> some View {
    if let on = model.beatsOn {
      let footageSeconds = model.beatMarks(on).footage
      let count = footageSeconds.count
      inspectorSection("Beat Markers", reset: count > 0 ? {
        model.cancelAutoBeats()
        model.change("Clear beats", remake: false) { c in
          var any = false
          switch on {
          case .piece(let idx):
            if c.setAutoBeats(idx, nil) { any = true }
            for s in footageSeconds where c.deleteBeat(idx, footage: s) { any = true }
          case .track(let idx):
            if c.setAutoTrackBeats(idx, nil) { any = true }
            for s in footageSeconds where c.deleteTrackBeat(idx, footage: s) { any = true }
          case .overlay(let idx):
            if c.setAutoClipOverlayBeats(idx, nil) { any = true }
            for s in footageSeconds where c.deleteClipOverlayBeat(idx, footage: s) { any = true }
          }
          return any
        }
      } : nil) {
        PlayheadReader(model: model) { _ in
          let nearBeat = model.beatAtPlayhead(within: 0.08)
          HStack(spacing: 6) {
            if let beatSec = nearBeat {
              toolButton("Delete Beat", icon: "minus.circle") {
                model.deleteBeat(beatSec)
              }
            } else {
              toolButton("Add Beat", icon: "plus.circle") {
                model.addBeat()
              }
            }
            Text("\(count) beat\(count == 1 ? "" : "s")")
              .font(.system(size: 10.5, weight: .medium).monospacedDigit())
              .foregroundStyle(MacTheme.textMuted)
              .padding(.horizontal, 8)
              .frame(height: 28)
              .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 5))
          }
        }

        Toggle("Auto-detect beats", isOn: Binding(
          get: { model.autoBeatsOn },
          set: { model.setAutoBeats($0) }
        ))
        .font(.system(size: 11.5))
        .foregroundStyle(MacTheme.textSecondary)
        .tint(MacTheme.accent)

        Toggle("Snap cuts to beats", isOn: $snapToBeats)
          .font(.system(size: 11.5))
          .foregroundStyle(MacTheme.textSecondary)
          .tint(MacTheme.accent)

        if let problem = model.beatsProblem {
          HStack(spacing: 6) {
            Image(systemName: "info.circle.fill")
              .font(.system(size: 11))
              .foregroundStyle(MacTheme.accentText)
            Text(BeatsPanel.message(problem, sound: on.isTrack))
              .font(.system(size: 10.5))
              .foregroundStyle(MacTheme.textSecondary)
              .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 2)
            Button { model.beatsProblem = nil } label: {
              Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(MacTheme.textMuted)
            }
            .buttonStyle(.plain)
          }
          .padding(8)
          .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 6))
        }

        if model.beatsAdding {
          HStack(spacing: 6) {
            ProgressView().controlSize(.small)
            Text("Detecting beats…")
              .font(.system(size: 10.5))
              .foregroundStyle(MacTheme.textMuted)
            Spacer()
            Button { model.cancelAutoBeats() } label: {
              Image(systemName: "xmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(MacTheme.textMuted)
            }
            .buttonStyle(.plain)
          }
        } else if beatMarks?.autoOn == true {
          let levelVal = beatDensityDrag ?? (beatMarks?.levelSetting ?? 0)
          inspectorSliderRow(
            "Density",
            value: Binding(
              get: { levelVal },
              set: { beatDensityDrag = $0 }
            ),
            range: 0...1,
            displayScale: 100,
            formatted: "\(Int((levelVal * 100).rounded()))%",
            onCommit: {
              let finalVal = beatDensityDrag ?? (beatMarks?.levelSetting ?? 0)
              beatDensityDrag = nil
              model.setBeatLevel(finalVal)
            }
          )
        }
      }
    }
  }

  @ViewBuilder private func inlineVoiceChangerControls(activeFilter: String?, disabled: Bool) -> some View {
    if disabled {
      emptyHint("Photos don't have an audio track.")
    } else {
      let isCharacter = VoiceFilters.characters.contains { $0.id == activeFilter }
      inspectorSection("Voice Filters", reset: (activeFilter != nil && !isCharacter) ? { model.setAudioEffect(nil) } : nil) {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
          tileChip("Original", icon: "waveform", active: activeFilter == nil) {
            model.setAudioEffect(nil)
          }
          ForEach(VoiceFilters.all) { vf in
            tileChip(vf.name, icon: "mic.fill", active: activeFilter == vf.id) {
              model.setAudioEffect(vf.id)
            }
          }
        }
      }
      inspectorSection("Voice Characters", reset: isCharacter ? { model.setAudioEffect(nil) } : nil) {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
          tileChip("Original", icon: "waveform", active: activeFilter == nil) {
            model.setAudioEffect(nil)
          }
          ForEach(VoiceFilters.characters) { vf in
            tileChip(vf.name, icon: "theatermasks.fill", active: activeFilter == vf.id) {
              model.setAudioEffect(vf.id)
            }
          }
        }
      }
      if let extraVoice = EditorHostRuntime.shared.extraVoiceFilterChips(model: model, desktop: desktop) {
        extraVoice
      }
    }
  }

  // MARK: - Speed › Standard & Curve

  @ViewBuilder private func clipSpeedStandardControls(i: Int, p: TimelineCut.Piece) -> some View {
    if p.photo {
      emptyHint("Trim a photo's edges on the timeline to change its duration.")
    } else {
      inspectorSection("Standard", reset: {
        model.beginPanel("Speed"); model.setSpeed(1); model.endPanel("Speed")
      }) {
        speedLogSliderRow(
          speed: Binding(get: { model.cut.pieces.indices.contains(i) ? model.cut.pieces[i].speed : 1 },
                         set: { model.setSpeed($0) }),
          formatted: SpeedSlider.label(p.speed),
          onStart: { model.beginPanel("Speed") },
          onCommit: { model.endPanel("Speed") }
        )

        let sourceSpan = max(0.1, p.b - p.a)
        editableSpeedDurationRow(
          sourceSpan: sourceSpan,
          currentDuration: p.length,
          minSpeed: 0.1,
          maxSpeed: 100.0,
          onStart: { model.beginPanel("Speed") },
          onSetSpeed: { model.setSpeed($0) },
          onCommit: { model.endPanel("Speed") }
        )

        Toggle("Keep audio pitch", isOn: Binding(get: { !(model.cut.pieces.indices.contains(i) && model.cut.pieces[i].changePitch) },
                                                 set: { model.setChangePitch(!$0) }))
          .font(.system(size: 11.5)).foregroundStyle(MacTheme.textSecondary).tint(MacTheme.accentText)
      }

      inspectorSection("Smooth slow-mo") {
        let slowed = p.speed < 1.0
        HStack(spacing: 6) {
          optionPill("Off", active: p.smooth == nil) { model.setSmooth(nil) }
          ForEach(SmoothSlowMo.allCases, id: \.self) { way in
            optionPill(way.title, active: p.smooth == way) { model.setSmooth(way) }
          }
        }
        .disabled(!slowed)
        .opacity(slowed ? 1 : 0.45)
        if !slowed {
          Text("Available below 1.0× speed.")
            .font(.system(size: 10))
            .foregroundStyle(MacTheme.textMuted)
        }
      }
    }
  }

  @ViewBuilder private func overlaySpeedStandardControls(j: Int, o: TimelineCut.ClipOverlayItem) -> some View {
    if o.photo {
      emptyHint("Trim a photo overlay's edges on the timeline to change its duration.")
    } else {
      inspectorSection("Standard", reset: {
        model.beginClipOverlaySpeed(); model.setClipOverlaySpeed(1); model.endClipOverlaySpeed()
      }) {
        speedLogSliderRow(
          speed: Binding(get: { model.cut.clipOverlays.indices.contains(j) ? model.cut.clipOverlays[j].speed : 1 },
                         set: { model.setClipOverlaySpeed($0) }),
          formatted: SpeedSlider.label(o.speed),
          onStart: { model.beginClipOverlaySpeed() },
          onCommit: { model.endClipOverlaySpeed() }
        )

        editableSpeedDurationRow(
          sourceSpan: max(0.1, o.b - o.a),
          currentDuration: o.length,
          minSpeed: 0.1,
          maxSpeed: 100.0,
          onStart: { model.beginClipOverlaySpeed() },
          onSetSpeed: { model.setClipOverlaySpeed($0) },
          onCommit: { model.endClipOverlaySpeed() }
        )

        Toggle("Keep audio pitch", isOn: Binding(get: { !(model.cut.clipOverlays.indices.contains(j) && model.cut.clipOverlays[j].changePitch) },
                                                 set: { model.setClipOverlayChangePitch(!$0) }))
          .font(.system(size: 11.5)).foregroundStyle(MacTheme.textSecondary).tint(MacTheme.accentText)
      }

      inspectorSection("Smooth slow-mo") {
        let slowed = o.speed < 1.0
        HStack(spacing: 6) {
          optionPill("Off", active: o.smooth == nil) { model.setSmooth(nil) }
          ForEach(SmoothSlowMo.allCases, id: \.self) { way in
            optionPill(way.title, active: o.smooth == way) { model.setSmooth(way) }
          }
        }
        .disabled(!slowed)
        .opacity(slowed ? 1 : 0.45)
      }
    }
  }

  private func editableSpeedDurationRow(
    sourceSpan: Double,
    currentDuration: Double,
    minSpeed: Double,
    maxSpeed: Double,
    onStart: @escaping () -> Void,
    onSetSpeed: @escaping (Double) -> Void,
    onCommit: @escaping () -> Void
  ) -> some View {
    let minDur = max(0.1, sourceSpan / max(0.1, maxSpeed))
    let maxDur = max(minDur + 0.1, sourceSpan / max(0.1, minSpeed))
    return HStack(spacing: 6) {
      Text("Duration")
        .font(.system(size: 11))
        .foregroundStyle(MacTheme.textSecondary)
        .frame(width: 62, alignment: .leading)
      InspectorValuePill(
        value: Binding(
          get: { max(minDur, min(maxDur, currentDuration)) },
          set: { targetDur in
            let clampedDur = max(minDur, min(maxDur, targetDur))
            let newSpeed = min(maxSpeed, max(minSpeed, sourceSpan / max(0.05, clampedDur)))
            onSetSpeed(newSpeed)
          }
        ),
        range: minDur...maxDur,
        formatted: String(format: "%.1fs", currentDuration)
      ) { editing in
        if editing { onStart() } else { onCommit() }
      }
      Text("Drag or click to type")
        .font(.system(size: 9.5))
        .foregroundStyle(MacTheme.textMuted)
      Spacer(minLength: 0)
    }
  }

  /// Piecewise-log 0.1x…100x Speed slider matching `SpeedSlider`'s precision while keeping direct numeric entry.
  private func speedLogSliderRow(
    speed: Binding<Double>,
    formatted: String,
    onStart: @escaping () -> Void,
    onCommit: @escaping () -> Void
  ) -> some View {
    HStack(spacing: 6) {
      Text("Speed")
        .font(.system(size: 11))
        .foregroundStyle(MacTheme.textSecondary)
        .frame(width: 62, alignment: .leading)
        .lineLimit(1)
      InspectorSlider(
        value: Binding(
          get: { SpeedSlider.position(speed.wrappedValue, top: 100) },
          set: { u in
            let s = SpeedSlider.speed(u, top: 100)
            speed.wrappedValue = (s * 10).rounded() / 10
          }
        ),
        range: 0...1
      ) { editing in
        if editing { onStart() } else { onCommit() }
      }
      InspectorValuePill(value: speed, range: 0.1...100.0, formatted: formatted) { editing in
        if editing { onStart() } else { onCommit() }
      }
    }
  }

  @ViewBuilder private func clipSpeedCurveControls(index: Int, isOverlay: Bool, photo: Bool) -> some View {
    if photo {
      emptyHint("Speed curves apply to video clips.")
    } else {
      let piece = model.speedSubject(index, overlay: isOverlay)
      let activeCurve = piece?.velocity == nil ? piece?.curve : nil
      let isCustom = activeCurve?.isCustom == true
      let activeKind = isCustom ? SpeedCurve.custom : activeCurve?.kind

      inspectorSection("Speed Curve", reset: activeCurve != nil ? { model.setCurve(nil) } : nil) {
        HStack(spacing: 6) {
          Text("Duration")
            .font(.system(size: 11))
            .foregroundStyle(MacTheme.textSecondary)
          Spacer()
          Text(SpeedSlider.duration(piece.map { $0.b - $0.a } ?? 0))
            .foregroundStyle(MacTheme.textMuted)
          Image(systemName: "arrow.right")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(MacTheme.accentText)
          Text(SpeedSlider.duration(piece?.length ?? 0))
            .foregroundStyle(MacTheme.textPrimary)
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())

        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
          tileChip("None", icon: "circle.slash", active: activeCurve == nil && piece?.velocity == nil) {
            model.setCurve(nil)
          }
          tileChip("Custom", icon: "slider.horizontal.3", active: isCustom) {
            model.setCurve(SpeedCurve.custom)
          }
          ForEach(SpeedCurve.presets, id: \.kind) { preset in
            Button { model.setCurve(preset.kind) } label: {
              MacCurveThumb(title: preset.title, points: preset.points, active: !isCustom && activeKind == preset.kind)
            }
            .buttonStyle(.plain)
          }
        }

        if let curve = activeCurve {
          MacInlineSpeedCurveGraph(model: model, index: index, isOverlay: isOverlay, curve: curve)
            .padding(.top, 4)

          Toggle("Keep audio pitch", isOn: Binding(
            get: { !(piece?.changePitch ?? false) },
            set: { keep in
              if isOverlay { model.setClipOverlayChangePitch(!keep) }
              else { model.setChangePitch(!keep) }
            }
          ))
          .font(.system(size: 11.5)).foregroundStyle(MacTheme.textSecondary).tint(MacTheme.accentText)

          let slowed = piece?.slowed == true
          VStack(alignment: .leading, spacing: 5) {
            Text("Smooth slow-mo")
              .font(.system(size: 11))
              .foregroundStyle(MacTheme.textSecondary)
            HStack(spacing: 5) {
              optionPill("Off", active: piece?.smooth == nil) { model.setSmooth(nil) }
              ForEach(SmoothSlowMo.allCases, id: \.self) { way in
                optionPill(way.title, active: piece?.smooth == way) { model.setSmooth(way) }
              }
            }
            .disabled(!slowed)
            .opacity(slowed ? 1 : 0.45)
          }
          .padding(.top, 2)
        }
      }

      let activeVelocity = piece?.velocity
      inspectorSection("Velocity FX", reset: activeVelocity != nil ? { model.pickVelocity(nil) } : nil) {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
          tileChip("None", icon: "circle.slash", active: activeVelocity == nil) {
            model.pickVelocity(nil)
          }
          ForEach(Velocity.effects, id: \.kind) { eff in
            let on = activeVelocity?.kind == eff.kind
            Button { model.pickVelocity(eff.kind) } label: {
              VStack(spacing: 4) {
                ZStack {
                  RoundedRectangle(cornerRadius: 5)
                    .fill(MacTheme.windowBg)
                    .frame(height: 40)
                  if let thumb = model.velocityThumb(eff.kind) {
                    Image(uiImage: thumb)
                      .resizable()
                      .scaledToFill()
                      .frame(height: 40)
                      .clipped()
                  } else {
                    Image(systemName: "bolt.fill")
                      .font(.system(size: 13, weight: .semibold))
                      .foregroundStyle(on ? MacTheme.accentText : MacTheme.textSecondary)
                  }
                }
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(on ? MacTheme.accent : Color.white.opacity(0.08), lineWidth: on ? 1.75 : 1))

                Text(eff.title)
                  .font(.system(size: 9.5, weight: on ? .semibold : .regular))
                  .foregroundStyle(on ? MacTheme.accentText : MacTheme.textSecondary)
                  .lineLimit(1)
              }
            }
            .buttonStyle(.plain)
          }
        }

        if let vel = activeVelocity {
          let sources = model.velocitySources(index, overlay: isOverlay)
          HStack(spacing: 6) {
            Text("Audio")
              .font(.system(size: 11))
              .foregroundStyle(MacTheme.textSecondary)
              .frame(width: 56, alignment: .leading)
            Menu {
              ForEach(sources, id: \.id) { s in
                Button { model.adjustVelocity(source: s.id) } label: {
                  if s.id == vel.source { Label(s.title, systemImage: "checkmark") } else { Text(s.title) }
                }
              }
            } label: {
              dropdownLabel(sources.first { $0.id == vel.source }?.title ?? "Sound")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)

            Button { model.refreshVelocity() } label: {
              Image(systemName: "arrow.clockwise")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(MacTheme.textSecondary)
                .frame(width: 24, height: 24)
                .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
            .help("Re-analyze beats")
          }
          .padding(.top, 4)

          let freqVal = velocityFreqDrag ?? Double(vel.frequencySetting)
          inspectorSliderRow(
            "Beats",
            value: Binding(get: { freqVal }, set: { velocityFreqDrag = $0.rounded() }),
            range: 1...5,
            formatted: "\(Int(freqVal.rounded())) / 5",
            onCommit: {
              let finalVal = Int((velocityFreqDrag ?? Double(vel.frequencySetting)).rounded())
              velocityFreqDrag = nil
              model.adjustVelocity(frequency: finalVal)
            }
          )

          let speedVal = velocitySpeedDrag ?? vel.speedSetting
          inspectorSliderRow(
            "Speed",
            value: Binding(get: { speedVal }, set: { velocitySpeedDrag = $0 }),
            range: 0...1,
            displayScale: 100,
            formatted: "\(Int((speedVal * 100).rounded()))%",
            onCommit: {
              let finalVal = velocitySpeedDrag ?? vel.speedSetting
              velocitySpeedDrag = nil
              model.adjustVelocity(speed: finalVal)
            }
          )

          let intVal = velocityIntensityDrag ?? vel.strength
          inspectorSliderRow(
            "Intensity",
            value: Binding(get: { intVal }, set: { velocityIntensityDrag = $0 }),
            range: 0...1,
            displayScale: 100,
            formatted: "\(Int((intVal * 100).rounded()))%",
            onCommit: {
              let finalVal = velocityIntensityDrag ?? vel.strength
              velocityIntensityDrag = nil
              model.adjustVelocity(intensity: finalVal)
            }
          )

          Toggle("Keep audio pitch", isOn: Binding(
            get: { !(piece?.changePitch ?? false) },
            set: { keep in
              if isOverlay { model.setClipOverlayChangePitch(!keep) }
              else { model.setChangePitch(!keep) }
            }
          ))
          .font(.system(size: 11.5)).foregroundStyle(MacTheme.textSecondary).tint(MacTheme.accentText)
        }
      }
    }
  }

  // MARK: - Animation › In | Out | Combo (Inline Grid + Duration Slider)

  @ViewBuilder private func inlineAnimationControls(clipLength: Double, activeCombo: String?) -> some View {
    let isOut = desktop.animSubTab == .exit
    let isCombo = desktop.animSubTab == .combo
    let currentMotion = isOut ? model.selectedMotion.exit : model.selectedMotion.enter
    let maxDur = max(0.2, min(5.0, clipLength))

    inspectorSection(desktop.animSubTab.title + " Animation", reset: (isCombo ? activeCombo != nil : currentMotion != nil) ? {
      if isCombo { model.setCombo(nil) } else { model.setMotion(out: isOut, kind: nil) }
    } : nil) {
      HStack(spacing: 5) {
        optionPill("All", active: !animFavoritesOnly) { animFavoritesOnly = false }
        optionPill("★ Favorites", active: animFavoritesOnly) { animFavoritesOnly = true }
      }

      if isCombo {
        // (an upper-track clip is drawn from the move alone: the ones that are light, tiles, layers or a loop do nothing
        // there; one already on the clip stays listed, so it can be seen and turned off)
        let offered: [ClipAnimations.Combo] = model.selectedClipOverlay == nil ? ClipAnimations.combos
          : ClipAnimations.combos.filter { ClipAnimations.movesAnOverlay($0.id) || $0.id == activeCombo }
        let items = animFavoritesOnly ? offered.filter { favorites.isAnimationFavorite("combo:\($0.id)") } : offered
        if items.isEmpty {
          Text("Click the star on any animation to save it to Favorites.")
            .font(.system(size: 10.5))
            .foregroundStyle(MacTheme.textMuted)
            .padding(.vertical, 10)
        } else {
          LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
            if !animFavoritesOnly {
              tileChip("None", icon: "circle.slash", active: activeCombo == nil) {
                model.setCombo(nil)
              }
            }
            ForEach(items, id: \.id) { c in
              let favKey = "combo:\(c.id)"
              Button { model.setCombo(c.id) } label: {
                MacAnimThumb(
                  id: c.id,
                  title: c.name,
                  slot: .combo,
                  active: activeCombo == c.id,
                  isFavorite: favorites.isAnimationFavorite(favKey),
                  onToggleFavorite: { favorites.toggleAnimation(favKey) }
                )
              }
              .buttonStyle(.plain)
              .contextMenu {
                Button(favorites.isAnimationFavorite(favKey) ? "Remove from Favorites" : "Add to Favorites") {
                  favorites.toggleAnimation(favKey)
                }
              }
            }
          }
        }
      } else {
        let items = animFavoritesOnly ? ClipAnimations.moves.filter { favorites.isAnimationFavorite($0.id) } : ClipAnimations.moves
        if items.isEmpty {
          Text("Click the star on any animation to save it to Favorites.")
            .font(.system(size: 10.5))
            .foregroundStyle(MacTheme.textMuted)
            .padding(.vertical, 10)
        } else {
          LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
            if !animFavoritesOnly {
              tileChip("None", icon: "circle.slash", active: currentMotion == nil) {
                model.setMotion(out: isOut, kind: nil)
              }
            }
            ForEach(items, id: \.id) { m in
              Button { model.setMotion(out: isOut, kind: m.id) } label: {
                MacAnimThumb(
                  id: m.id,
                  title: m.name,
                  slot: desktop.animSubTab,
                  active: currentMotion?.kind == m.id,
                  isFavorite: favorites.isAnimationFavorite(m.id),
                  onToggleFavorite: { favorites.toggleAnimation(m.id) }
                )
              }
              .buttonStyle(.plain)
              .contextMenu {
                Button(favorites.isAnimationFavorite(m.id) ? "Remove from Favorites" : "Add to Favorites") {
                  favorites.toggleAnimation(m.id)
                }
              }
            }
          }
        }

        if let cur = currentMotion {
          let dur = cur.dur ?? 0.5
          inspectorSliderRow("Duration",
                          value: Binding(get: { dur }, set: { model.setMotionLength(out: isOut, $0, editing: true) }),
                          range: 0.1...maxDur,
                          formatted: String(format: "%.1fs", dur),
                          onCommit: {
                            let latest = (isOut ? model.selectedMotion.exit?.dur : model.selectedMotion.enter?.dur) ?? dur
                            model.setMotionLength(out: isOut, latest, editing: false)
                          })
            .padding(.top, 6)
        }
      }
    }
  }

  // MARK: - Adjustment › LUT Section (.cube 3D LUT + Strength) & Before/After Compare

  @ViewBuilder private var beforeAfterCompareButton: some View { beforeAfterCompare(compact: false) }
  /// `compact`: the eye without its word, for a footer that's already full.
  @ViewBuilder private func beforeAfterCompare(compact: Bool) -> some View {
    HStack(spacing: 4) {
      Image(systemName: holdingGradeCompare ? "eye.slash" : "eye")
        .font(.system(size: 10.5, weight: .semibold))
      if !compact {
        Text(holdingGradeCompare ? "Original" : "Compare")
          .font(.system(size: 10.5, weight: .medium))
      }
    }
    .foregroundStyle(holdingGradeCompare ? MacTheme.accentText : MacTheme.textSecondary)
    .padding(.horizontal, 8)
    .frame(height: 26)
    .background(holdingGradeCompare ? MacTheme.toggleWell : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
    .contentShape(Rectangle())
    .gesture(
      DragGesture(minimumDistance: 0)
        .onChanged { _ in
          if !holdingGradeCompare {
            holdingGradeCompare = true
            model.setGradeBypass(true)
          }
        }
        .onEnded { _ in
          holdingGradeCompare = false
          model.setGradeBypass(false)
        }
    )
    .help("Hold to compare original ungraded video")
  }

  @ViewBuilder private func inlineLUTSection(
    currentName: String?,
    currentBuiltin: Bool,
    strength: Double,
    liveStrength: @escaping () -> Double,
    armKey: String,
    onPick: @escaping (String?, Bool) -> Void,
    onStrength: @escaping (Double, Bool) -> Void
  ) -> some View {
    let customNames = MyLooks.shared.names
    let lutActive = currentName != nil
    let displayTitle: String = {
      guard let name = currentName else { return "None" }
      return currentBuiltin ? (Filters.shownName(name) ?? name) : name
    }()
    inspectorSection("LUT (.cube)", toggle: Binding(
      // (ticked with no look: Name stays None and the picture as it is until one is chosen from the menu)
      get: { lutActive || lutArmed == armKey },
      set: { on in
        if on {
          lutArmed = armKey
        } else {
          lutArmed = nil
          if lutActive { onPick(nil, false) }
        }
      }
    ), reset: lutActive ? { onPick(nil, false) } : nil) {
      HStack(spacing: 6) {
        Text("Name")
          .font(.system(size: 11))
          .foregroundStyle(MacTheme.textSecondary)
          .frame(width: 42, alignment: .leading)

        Menu {
          Button("None") { onPick(nil, false) }
          if !customNames.isEmpty {
            Section("My .cube LUTs") {
              ForEach(customNames, id: \.self) { name in
                Button {
                  onPick(name, false)
                } label: {
                  HStack {
                    Text(name)
                    if currentName == name && !currentBuiltin { Image(systemName: "checkmark") }
                  }
                }
              }
            }
          }
          if !Filters.all.isEmpty {
            Section("Built-in Looks") {
              ForEach(Filters.all, id: \.name) { f in
                Button {
                  onPick(f.name, true)
                } label: {
                  HStack {
                    Text(f.name)
                    if currentName == f.name && currentBuiltin { Image(systemName: "checkmark") }
                  }
                }
              }
            }
          }
          Divider()
          Button("Import .cube LUT…", action: actions.importLook)
        } label: {
          HStack(spacing: 6) {
            Text(displayTitle)
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(lutActive ? MacTheme.textPrimary : MacTheme.textMuted)
              .lineLimit(1)
            Spacer(minLength: 4)
            Image(systemName: "chevron.up.chevron.down")
              .font(.system(size: 9, weight: .semibold))
              .foregroundStyle(MacTheme.textMuted)
          }
          .padding(.horizontal, 8)
          .frame(height: 26)
          .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
          .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(lutActive ? MacTheme.accent.opacity(0.55) : Color.white.opacity(0.08), lineWidth: 1))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)

        Button(action: actions.importLook) {
          Image(systemName: "square.and.arrow.down")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MacTheme.accentText)
            .frame(width: 26, height: 26)
            .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help("Import custom .cube 3D LUT file")
      }

      if lutActive {
        let row = MacLUTStrengthRow(drawn: strength, live: liveStrength, write: onStrength)
        inspectorSliderRow(
          "Strength",
          value: Binding(get: { row.drawn }, set: { row.change($0) }),
          range: 0...1,
          displayScale: 100,
          formatted: "\(Int((row.drawn * 100).rounded()))%",
          // (the strength as the cut has it now: a typed number commits before this row is drawn again with it)
          onCommit: { row.commit() }
        )
      }
    }
  }

  // MARK: - Adjustment › All 15 Adjust.tools Sliders + Clip Filter

  @ViewBuilder private func adjustGroupsView(
    values: [String: Double],
    liveValues: @escaping () -> [String: Double],
    keyframeable: Bool = false,
    onChange: @escaping (String, Double?, Bool) -> Void,
    onResetGroup: @escaping ([String]) -> Void
  ) -> some View {
    let byKey = Dictionary(uniqueKeysWithValues: Adjust.tools.map { ($0.key, $0) })
    let colorKeys = ["temperature", "tint", "saturation"]   // (Temp, Hue: the tint, green to magenta; Saturation)
    let lightKeys = ["exposure", "brightness", "contrast", "highlights", "shadows", "whites", "blacks", "brilliance"]
    let effectKeys = ["sharpen", "clarity", "fade", "vignette", "grain"]

    adjustSection("Color", keys: colorKeys, byKey: byKey, values: values, liveValues: liveValues, keyframeable: keyframeable, onChange: onChange, onResetGroup: onResetGroup)
    adjustSection("Lightness", keys: lightKeys, byKey: byKey, values: values, liveValues: liveValues, keyframeable: keyframeable, onChange: onChange, onResetGroup: onResetGroup)
    adjustSection("Effects", keys: effectKeys, byKey: byKey, values: values, liveValues: liveValues, keyframeable: keyframeable, onChange: onChange, onResetGroup: onResetGroup)
  }

  private func adjustSection(
    _ title: String,
    keys: [String],
    byKey: [String: Adjust.Tool],
    values: [String: Double],
    liveValues: @escaping () -> [String: Double],
    keyframeable: Bool,
    onChange: @escaping (String, Double?, Bool) -> Void,
    onResetGroup: @escaping ([String]) -> Void
  ) -> some View {
    let tools = keys.compactMap { byKey[$0] }
    let anySet = tools.contains { values[$0.key] != nil }
    return inspectorSection(title, keyframeNav: keyframeable, reset: anySet ? { onResetGroup(keys) } : nil) {
      ForEach(tools, id: \.key) { tool in
        let sliderVal = tool.slider(values[tool.key])
        let range: ClosedRange<Double> = tool.centred ? -50...50 : 0...100
        inspectorSliderRow(
          tool.name,
          value: Binding(
            get: { sliderVal },
            set: { v in onChange(tool.key, tool.grade(v), true) }
          ),
          range: range,
          formatted: "\(Int(sliderVal.rounded()))",
          keyframeable: keyframeable,
          trackGradient: Self.adjustSliderGradient(for: tool.key),
          onCommit: {
            let cur = tool.slider(liveValues()[tool.key])
            onChange(tool.key, tool.grade(cur), false)
          }
        )
      }
    }
  }

  private static func adjustSliderGradient(for key: String) -> [Color]? {
    switch key {
    case "temperature":
      return [
        Color(red: 0.22, green: 0.56, blue: 0.98),
        Color(white: 0.55),
        Color(red: 0.98, green: 0.72, blue: 0.20)
      ]
    case "tint":
      return [
        Color(red: 0.30, green: 0.82, blue: 0.42),
        Color(white: 0.55),
        Color(red: 0.90, green: 0.32, blue: 0.82)
      ]
    case "saturation":
      return [
        Color(white: 0.42),
        Color(red: 0.92, green: 0.44, blue: 0.32),
        Color(red: 0.96, green: 0.78, blue: 0.24),
        Color(red: 0.24, green: 0.78, blue: 0.86)
      ]
    default:
      return nil
    }
  }

  @ViewBuilder private func inlineClipFilterControls(filterName: String?, filterBuiltin: Bool, amount: Double, isOverlay: Bool) -> some View {
    inspectorSection(filterName ?? "No Filter", reset: filterName != nil ? { model.setFilter(nil) } : nil) {
      if filterName != nil {
        inspectorSliderRow("Strength",
                        value: Binding(get: { amount }, set: { model.setFilterAmount($0, editing: true) }),
                        range: 0...1,
                        displayScale: 100,
                        formatted: "\(Int((amount * 100).rounded()))%",
                        keyframeable: true,
                        onCommit: {
                          let latest: Double = {
                            if isOverlay, let j = model.selectedClipOverlay, model.cut.clipOverlays.indices.contains(j) {
                              return model.cut.clipOverlays[j].filterAmount
                            }
                            if let i = model.selected, model.cut.pieces.indices.contains(i) {
                              return model.cut.pieces[i].filterAmount
                            }
                            return amount
                          }()
                          model.setFilterAmount(latest, editing: false)
                        })
        if !isOverlay {
          HStack(spacing: 6) {
            toolButton("Apply to all", icon: "square.stack.3d.up") { model.applyFilterToAll() }
            toolButton("Remove", icon: "xmark.circle") { model.setFilter(nil) }
          }
        }
      } else {
        Text(Filters.all.isEmpty ? "Pick one of your looks from the Filters tab, or import a .cube LUT there." : "Pick a filter below or from the Filters tab.")
          .font(.system(size: 11))
          .foregroundStyle(MacTheme.textMuted)
      }
    }

    if !Filters.all.isEmpty {
      inspectorSection("Built-in Filters") {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
          tileChip("None", icon: "circle.slash", active: filterName == nil) {
            model.setFilter(nil)
          }
          ForEach(Filters.all, id: \.name) { f in
            let on = filterName == f.name && filterBuiltin
            filterThumbTile(f.name, thumb: model.filterThumb(f.name, builtIn: true), active: on) {
              model.setFilter(f.name, builtIn: true)
            }
          }
        }
      }
    }
  }

  // MARK: - Adjustment › Basic's Smart tools

  /// Auto adjust, Color match and Color correction, first in Adjustment › Basic: the same Smart tools as
  /// TimelineAdjust.swift, on the selected clip or overlay. Each is worked out on the device from its own frame
  /// (SmartColor). Ticking one sets it at the standard strength, one undo step; its Intensity slider is one undo
  /// step per drag; unticking takes it off, one step. Color match's reference comes from the editor's picker.
  @ViewBuilder private func inlineSmartColorTools(maps: [String: [String: [Double]]]) -> some View {
    let smart = maps["smart"] ?? [:]
    inspectorSection("Smart Tools") {
      smartColorRow("Auto adjust", key: "auto", icon: "wand.and.stars", strength: smart["auto"]?.first)
      smartColorRow("Color match", key: "match", icon: "eyedropper.halffull", strength: smart["match"]?.first)
      smartColorRow("Color correction", key: "correct", icon: "drop.halffull", strength: smart["correct"]?.first)
    }
  }

  /// One Smart tool: its tick box and name (Color match: a button to choose the reference), then its Intensity while set.
  @ViewBuilder private func smartColorRow(_ title: String, key: String, icon: String, strength: Double?) -> some View {
    let on = strength != nil
    let busy = model.busyOnSelected
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 6) {
        Button {
          if on { model.resetMap("smart", only: key) }
          else if key == "match" { actions.chooseColorMatch() }
          else { Task { await model.pickSmart(key) } }
        } label: {
          HStack(spacing: 6) {
            Image(systemName: on ? "checkmark.square.fill" : "square")
              .font(.system(size: 12.5))
              .foregroundStyle(on ? MacTheme.accentText : MacTheme.textMuted)
            Image(systemName: icon).font(.system(size: 11, weight: .medium)).foregroundStyle(MacTheme.textSecondary)
            Text(title).font(.system(size: 11.5)).foregroundStyle(MacTheme.textPrimary)
            Spacer(minLength: 0)
          }
          .frame(minHeight: 22)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy && !on)
        .accessibilityLabel(title)
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("mac.smart.\(key)")
        if key == "match" {
          Button(on ? "Change…" : "Choose…") { actions.chooseColorMatch() }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(MacTheme.accentText)
            .buttonStyle(.plain)
            .disabled(busy)
            .accessibilityIdentifier("mac.smart.matchChoose")
        }
      }
      if let strength {
        let shown = (strength * 100).rounded()
        inspectorSliderRow(
          "Intensity",
          value: Binding(get: { shown }, set: { model.setSmartStrength(key, $0 / 100, editing: true) }),
          range: 0...100,
          formatted: "\(Int(shown))",
          onCommit: {
            let live = model.cutoutTarget.flatMap { model.targetSmart($0, key)?.first } ?? strength
            model.setSmartStrength(key, live, editing: false)
          }
        )
        .accessibilityIdentifier("mac.smart.\(key).strength")
      }
    }
  }

  @ViewBuilder private func inlineAdjustProTools(isOverlay: Bool) -> some View {
    let isPhoto: Bool = {
      if isOverlay, let j = model.selectedClipOverlay, model.cut.clipOverlays.indices.contains(j) {
        return model.cut.clipOverlays[j].photo
      }
      if let i = model.selected, model.cut.pieces.indices.contains(i) {
        return model.cut.pieces[i].photo
      }
      return false
    }()
    let tools = QualityControls.tools.filter { !(isOverlay && $0.key == "flow") }
    let anyQualitySet = tools.contains { model.qualityLevel($0.key) > 0 }
    let busy = model.analysing != nil

    inspectorSection("Video Quality", reset: (anyQualitySet && !busy) ? { model.resetQuality() } : nil) {
      let allEnhanced = ["enhance", "denoise", "auto"].allSatisfy { model.qualityLevel($0) > 0 }
      toolButton(allEnhanced ? "Enhanced (HD + Denoise + Auto)" : "One-Click Enhance", icon: "wand.and.rays", accent: !allEnhanced) {
        guard model.analysing == nil else { return }
        Task { await model.enhanceSelected() }
      }
      .disabled(busy)

      if let prog = model.analysing {
        VStack(alignment: .leading, spacing: 4) {
          ProgressView(value: prog)
            .tint(MacTheme.accent)
          Text("Analyzing clip… \(Int((prog * 100).rounded()))%")
            .font(.system(size: 10, weight: .medium).monospacedDigit())
            .foregroundStyle(MacTheme.textMuted)
        }
      }

      ForEach(tools) { tool in
        let disabledForPhoto = isPhoto && QualityControls.acrossFrames.contains(tool.key)
        let curStep = model.qualityLevel(tool.key)
        VStack(alignment: .leading, spacing: 4) {
          Text(tool.name)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(MacTheme.textSecondary)
          HStack(spacing: 4) {
            ForEach(Array(tool.steps.enumerated()), id: \.offset) { stepIdx, stepTitle in
              let compactTitle = stepTitle == "Minimal cropping" ? "Minimal" : stepTitle == "Recommended" ? "Rec." : stepTitle == "Most stable" ? "Stable" : stepTitle == "Portrait HD" ? "Portrait" : stepTitle
              optionPill(compactTitle, active: curStep == stepIdx) {
                guard model.analysing == nil else { return }
                Task { await model.setQuality(tool.key, stepIdx) }
              }
            }
          }
        }
        .disabled(busy || disabledForPhoto)
        .opacity(disabledForPhoto ? 0.4 : 1)
      }
    }

    inspectorSection("Color Presets") {
      let curValues = model.selectedAdjust
      let curMaps: [String: [String: [Double]]] = {
        if isOverlay, let j = model.selectedClipOverlay, model.cut.clipOverlays.indices.contains(j) {
          return model.cut.clipOverlays[j].maps
        }
        if let i = model.selected, model.cut.pieces.indices.contains(i) {
          return model.cut.pieces[i].maps
        }
        return [:]
      }()
      let matched = savedPresets.matching(values: curValues, maps: AdjustPresetControls.saved(curMaps))
      if !savedPresets.list.isEmpty {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
          ForEach(savedPresets.list) { preset in
            optionPill(preset.name, active: matched?.id == preset.id) {
              model.applyAdjustPreset(preset.values, maps: AdjustPresetControls.kept(preset.maps, from: curMaps))
            }
            .contextMenu {
              Button {
                renamePresetName = preset.name
                renamingPreset = preset
              } label: { Label("Rename", systemImage: "pencil") }
              Button(role: .destructive) {
                savedPresets.remove(preset.id)
              } label: { Label("Delete", systemImage: "trash") }
            }
          }
        }
      } else {
        Text("Save a color grade using Save Preset below to reuse it across clips.")
          .font(.system(size: 10.5))
          .foregroundStyle(MacTheme.textMuted)
      }
      toolButton("Browse & Save Color Presets…", icon: "swatchpalette") {
        actions.openAdjustTab(.presets)
      }
    }
  }

  @ViewBuilder private func inlineCameraLogSection(currentValues: [String: Double], currentMaps: [String: [String: [Double]]]) -> some View {
    let matchedID: String? = MacCameraLogProfile.all.first(where: { profile in
      AdjustPresets.trimmed(currentValues) == AdjustPresets.trimmed(profile.values)
        && AdjustPresetControls.saved(currentMaps) == profile.maps
    })?.id
    inspectorSection("Log → Rec.709 Input", reset: matchedID != nil ? { model.applyAdjustPreset([:], maps: AdjustPresetControls.kept([:], from: currentMaps)) } : nil) {
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 5) {
        ForEach(MacCameraLogProfile.all) { profile in
          optionPill(profile.name, active: matchedID == profile.id) {
            model.applyAdjustPreset(profile.values, maps: AdjustPresetControls.kept(profile.maps, from: currentMaps))
            model.show("Applied \(profile.name)", for: 1.5)
          }
          .help(profile.detail)
          .accessibilityIdentifier("mac.color.log.\(profile.id)")
        }
      }
    }
  }

  // MARK: - Audio Track Inspector (Basic | Voice Changer | Speed)

  private func audioTrackInspector(index j: Int, track t: TimelineCut.Track, batchCount: Int = 1) -> some View {
    VStack(spacing: 0) {
      // Top 46pt #303030 tab bar: Basic | Voice Changer | Speed
      VStack(spacing: 0) {
        HStack(spacing: 14) {
          ForEach(MacTrackSubTab.allCases) { tab in
            let on = desktop.trackSubTab == tab
            Button { desktop.trackSubTab = tab } label: {
              VStack(spacing: 0) {
                Spacer(minLength: 0)
                Text(tab.title)
                  .font(.system(size: 12, weight: on ? .semibold : .regular))
                  .foregroundStyle(on ? MacTheme.accentText : MacTheme.textSecondary)
                Spacer(minLength: 0)
                Rectangle().fill(on ? MacTheme.accent : Color.clear).frame(height: 2)
              }
              .frame(height: MacTheme.headerHeight)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
          Spacer()
          Text(batchCount > 1 ? "\(batchCount) tracks" : String(format: "%.1fs", t.length))
            .font(.system(size: 10.5).monospacedDigit())
            .foregroundStyle(batchCount > 1 ? MacTheme.accentText : MacTheme.textMuted)
        }
        .padding(.horizontal, 14)
        .frame(height: MacTheme.headerHeight)
        .background(MacTheme.headerBg)
        Rectangle().fill(MacTheme.hairline).frame(height: 1)
      }

      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          if batchCount > 1 {
            HStack(spacing: 6) {
              Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 10.5))
                .foregroundStyle(MacTheme.accentText)
              Text("\(batchCount) audio clips selected — Volume & Loudness apply to all")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(MacTheme.textPrimary)
              Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(MacTheme.accent.opacity(0.12))
            Rectangle().fill(MacTheme.subtleLine).frame(height: 1)
          }
          switch desktop.trackSubTab {
          case .basic:
            let v = t.keyframes.isEmpty ? model.cut.trackVolume(j) : model.cut.trackVolume(j, at: model.time)
            let fadeIn = fadeDragIn ?? (t.fadeInMs / 1000.0)
            let fadeOut = fadeDragOut ?? (t.fadeOutMs / 1000.0)
            let maxFade = max(0.5, min(10.0, t.length / 2.0))
            let enhanceVal = model.cut.trackEnhance(j)
            let removedVoice = model.cut.removeVoice.contains(t.clip)

            inspectorSection(t.title ?? t.name, keyframeNav: batchCount == 1, reset: {
              fadeDragIn = nil
              fadeDragOut = nil
              model.resetTrackVolumeAndFades()
            }) {
              inspectorSliderRow("Volume",
                              value: Binding(get: { Self.volumeToDb(v) }, set: { model.setTrackVolume(Self.dbToVolume($0)) }),
                              range: -60...20,
                              formatted: Self.formatVolumeDb(v),
                              keyframeable: batchCount == 1,
                              onStart: { model.beginPanel("Volume") },
                              onCommit: { model.endPanel("Volume") })

              inspectorSliderRow("Fade in",
                              value: Binding(get: { fadeIn }, set: { newIn in
                                fadeDragIn = newIn
                                model.setTrackFade(in: newIn)
                              }),
                              range: 0...maxFade,
                              formatted: String(format: "%.1fs", fadeIn),
                              onStart: { model.beginPanel("Fade") },
                              onCommit: { fadeDragIn = nil; model.endPanel("Fade") })

              inspectorSliderRow("Fade out",
                              value: Binding(get: { fadeOut }, set: { newOut in
                                fadeDragOut = newOut
                                model.setTrackFade(out: newOut)
                              }),
                              range: 0...maxFade,
                              formatted: String(format: "%.1fs", fadeOut),
                              onStart: { model.beginPanel("Fade") },
                              onCommit: { fadeDragOut = nil; model.endPanel("Fade") })
            }

            if t.kind != .effect {
              inlineNormalizeLoudnessSection(batchCount: batchCount)

              if batchCount == 1 {
                inspectorSection("Audio EQ", reset: t.filter != nil ? { model.setAudioEffect(nil) } : nil) {
                  MacAudioEQCard(
                    activeVoiceFilterID: t.filter,
                    onSelectFilter: { model.setAudioEffect($0) },
                    onAddVolumeAutomationPoint: { model.toggleKeyframeRow("Volume") }
                  )
                }
              }

              inspectorSection("Auto-Ducking", reset: !t.keyframes.isEmpty ? {
                model.clearTrackAutoDuck(j)
              } : nil) {
                HStack(spacing: 4) {
                  ForEach(TimelineCut.DuckSpeechSource.allCases) { src in
                    let active = desktop.autoDuckOptions.source == src
                    Button { desktop.autoDuckOptions.source = src } label: {
                      Text(src.title)
                        .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? MacTheme.accentForeground : MacTheme.textSecondary)
                        .frame(maxWidth: .infinity).frame(height: 24)
                        .background(active ? MacTheme.accent : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                  }
                }
                inspectorSliderRow("Duck",
                                value: $desktop.autoDuckOptions.duckDb,
                                range: -30.0...(-3.0),
                                formatted: String(format: "%.0f dB", desktop.autoDuckOptions.duckDb),
                                onCommit: {})
                inspectorSliderRow("Fade",
                                value: $desktop.autoDuckOptions.fadeSeconds,
                                range: 0.1...1.5,
                                formatted: String(format: "%.2fs", desktop.autoDuckOptions.fadeSeconds),
                                onCommit: {})
                HStack(spacing: 6) {
                  Button {
                    model.autoDuckTrack(j, options: desktop.autoDuckOptions)
                  } label: {
                    HStack(spacing: 5) {
                      Image(systemName: "waveform.badge.minus").font(.system(size: 11, weight: .semibold))
                      Text("Apply Auto-Duck").font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(MacTheme.accentForeground)
                    .frame(maxWidth: .infinity).frame(height: 28)
                    .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
                  }
                  .buttonStyle(.plain)
                }
              }

              inspectorSection("Audio Cleanup") {
                Toggle("Noise reduction", isOn: Binding(get: { model.trackReducesNoise }, set: { model.setTrackReduceNoise($0) }))
                  .font(.system(size: 11.5)).foregroundStyle(MacTheme.textSecondary).tint(MacTheme.accentText)
                Toggle("Enhance voice", isOn: Binding(get: { enhanceVal != nil }, set: { model.setEnhanceVoice($0) }))
                  .font(.system(size: 11.5)).foregroundStyle(MacTheme.textSecondary).tint(MacTheme.accentText)
                if let s = enhanceVal {
                  inspectorSliderRow("Strength",
                                  value: Binding(get: { s }, set: { model.setNoiseCleanup($0, editing: true) }),
                                  range: 0...1,
                                  displayScale: 100,
                                  formatted: "\(Int((s * 100).rounded()))%",
                                  onCommit: { model.setNoiseCleanup(model.cut.trackEnhance(j) ?? s, editing: false) })
                }
                Toggle("Remove vocals", isOn: Binding(get: { removedVoice }, set: { model.setTrackRemoveVoice($0) }))
                  .font(.system(size: 11.5)).foregroundStyle(MacTheme.textSecondary).tint(MacTheme.accentText)
              }
            }

            if t.sound == nil {
              inlineVoiceIsolationSection(trackIndex: j)
              inlineAudioChannelsSection(current: t.channelMode) { mode in
                model.setChannelMode(mode)
              }
            }
            if model.cut.trackTakesBeats(j) {
              inlineBeatMarkersSection(beatMarks: t.beatMarks)
            }

          case .voice:
            inlineVoiceChangerControls(activeFilter: t.filter, disabled: false)

          case .speed:
            inspectorSection("Audio Speed", reset: {
              model.beginPanel("Speed"); model.setTrackSpeed(1); model.endPanel("Speed")
            }) {
              speedLogSliderRow(
                speed: Binding(get: { t.speed }, set: { model.setTrackSpeed($0) }),
                formatted: SpeedSlider.label(t.speed),
                onStart: { model.beginPanel("Speed") },
                onCommit: { model.endPanel("Speed") }
              )
              editableSpeedDurationRow(
                sourceSpan: max(0.1, t.length * t.speed),
                currentDuration: t.length,
                minSpeed: 0.1,
                maxSpeed: 100.0,
                onStart: { model.beginPanel("Speed") },
                onSetSpeed: { model.setTrackSpeed($0) },
                onCommit: { model.endPanel("Speed") }
              )
              Toggle("Keep audio pitch", isOn: Binding(
                get: { !t.changePitch },
                set: { model.setTrackChangePitch(!$0) }
              ))
              .font(.system(size: 11.5)).foregroundStyle(MacTheme.textSecondary).tint(MacTheme.accentText)
            }
          }
        }
      }
    }
  }

  // MARK: - Text Inspector (2-Tier Desktop Hierarchy: Text | Animation)

  private func textPresetPicture(_ id: String, _ look: Cover.Look) -> UIImage? {
    if let img = MacTextPresetTileCache.tiles[id] { return img }
    var l = Cover.Layer(kind: .text, size: 0.16, text: "Aa")
    l.look = look
    guard let made = CoverPainter.text(l, frameWidth: 260) else { return nil }
    let img = UIImage(cgImage: made.image)
    MacTextPresetTileCache.tiles[id] = img
    return img
  }

  private func isTextPresetOn(_ item: TextStripItem, _ t: TimelineCut.TextItem) -> Bool {
    switch item.kind {
    case .none: return t.look == nil && t.style == Graphics.TextStyle.plain.rawValue
    case .label: return t.look == nil && (t.style == nil || t.style == Graphics.TextStyle.label.rawValue)
    case .outline: return t.look == nil && t.style == Graphics.TextStyle.outline.rawValue
    case .shadow: return t.look == nil && t.style == Graphics.TextStyle.shadow.rawValue
    case .look(let l): return t.look == l
    }
  }

  private func applyTextPreset(_ item: TextStripItem) {
    model.styleText("Text style") { c, i in
      switch item.kind {
      case .none: c.setTextLook(i, nil); c.setTextStyle(i, .plain)
      case .label: c.setTextLook(i, nil); c.setTextStyle(i, .label)
      case .outline: c.setTextLook(i, nil); c.setTextStyle(i, .outline)
      case .shadow: c.setTextLook(i, nil); c.setTextStyle(i, .shadow)
      case .look(let l): c.setTextLook(i, l)
      }
    }
  }

  private func textColorPaletteRow(
    label: String,
    undoName: String,
    currentHex: String?,
    apply: @escaping (inout TimelineCut, Int, String) -> Void
  ) -> some View {
    MacColorPaletteRow(
      label: label,
      currentHex: currentHex,
      eyedrop: actions.eyedrop,
      onLivePick: { hex in model.styleLive { c, i in apply(&c, i, hex) } },
      onCommitLive: { _ in model.endStyleLive(undoName) },
      onPick: { hex in model.styleText(undoName) { c, i in apply(&c, i, hex) } }
    )
    .id("\(undoName)-\(model.selectedText ?? -1)")
  }

  private func textInspector(
    index j: Int,
    item t: TimelineCut.TextItem,
    overrideTopTab: MacTextTopTab? = nil,
    overrideSubTab: MacTextSubTab? = nil,
    hideTopBar: Bool = false
  ) -> some View {
    let look = t.currentLook
    let typo = t.typography ?? EditDocument.Typography()
    let hasBoldItalicUnderline = typo.bold == true || typo.italic == true || typo.underline == true
    let activeTopTab = overrideTopTab ?? desktop.textTopTab
    let activeSubTab = overrideSubTab ?? desktop.textSubTab

    return VStack(spacing: 0) {
      if !hideTopBar {
        // Top 46pt #303030 tab bar: Text | Animation
        VStack(spacing: 0) {
          HStack(spacing: 16) {
            ForEach(MacTextTopTab.allCases) { tab in
              let on = desktop.textTopTab == tab
              Button { desktop.textTopTab = tab } label: {
                VStack(spacing: 0) {
                  Spacer(minLength: 0)
                  Text(tab.title)
                    .font(.system(size: 12, weight: on ? .semibold : .regular))
                    .foregroundStyle(on ? MacTheme.accentText : MacTheme.textSecondary)
                    .lineLimit(1)
                  Spacer(minLength: 0)
                  Rectangle().fill(on ? MacTheme.accent : Color.clear).frame(height: 2)
                }
                .frame(height: MacTheme.headerHeight)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
            }
            Spacer(minLength: 4)
            Text(String(format: "%.1fs", t.length))
              .font(.system(size: 10.5).monospacedDigit())
              .foregroundStyle(MacTheme.textMuted)
          }
          .padding(.horizontal, 14)
          .frame(height: MacTheme.headerHeight)
          .background(MacTheme.headerBg)
          Rectangle().fill(MacTheme.hairline).frame(height: 1)
        }
      }

      switch activeTopTab {
      case .text:
        if overrideSubTab == nil {
          subTabStrip(items: MacTextSubTab.allCases, active: desktop.textSubTab, title: \.title) { desktop.textSubTab = $0 }
        }

        switch activeSubTab {
        case .basic:
          ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 0) {
              // 1. Text Box + Per-Word Selection + One-Tap Preset Styles Strip
              inspectorSection("Text") {
                TextField("Enter text…", text: $inlineTextDraft, selection: $inlineTextSelection, axis: .vertical)
                  .textFieldStyle(.plain)
                  .font(.system(size: 12.5))
                  .foregroundStyle(MacTheme.textPrimary)
                  .tint(MacTheme.accent)
                  .lineLimit(2...5)
                  .padding(8)
                  .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 5))
                  .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(inlineTextFocused ? MacTheme.accent : Color.white.opacity(0.08), lineWidth: 1))
                  .focused($inlineTextFocused)
                  .onAppear {
                    inlineTextDraft = t.lines.joined(separator: "\n")
                    if desktop.pendingFocusTextInput {
                      desktop.pendingFocusTextInput = false
                      inlineTextSelection = TextSelection(insertionPoint: inlineTextDraft.endIndex)
                      // (a new text's placeholder is selected whole, so typing replaces it; set with the focus, after
                      // the change of text below has cleared the selection)
                      let placeholder = TimelineEditorModel.desktopTextFocusSelectsAll(t.lines)
                      DispatchQueue.main.async {
                        if placeholder { inlineTextSelection = TextSelection(range: inlineTextDraft.startIndex..<inlineTextDraft.endIndex) }
                        inlineTextFocused = true
                      }
                    }
                  }
                  .onChange(of: t.token.id) { _, _ in
                    model.endTyping()
                    model.wordRange = nil
                    inlineTextSelection = nil
                    inlineTextDraft = t.lines.joined(separator: "\n")
                  }
                  .onChange(of: model.historyRevision) { _, _ in
                    let joined = (model.cut.texts.indices.contains(j) ? model.cut.texts[j].lines : t.lines).joined(separator: "\n")
                    if inlineTextDraft != joined {
                      inlineTextSelection = nil
                      inlineTextDraft = joined
                    }
                  }
                  .onChange(of: desktop.focusTextInputCounter) { _, _ in
                    desktop.pendingFocusTextInput = false
                    inlineTextDraft = t.lines.joined(separator: "\n")
                    inlineTextSelection = TextSelection(insertionPoint: inlineTextDraft.endIndex)
                    // (as on appearing: a placeholder is selected whole)
                    let placeholder = TimelineEditorModel.desktopTextFocusSelectsAll(t.lines)
                    DispatchQueue.main.async {
                      if placeholder { inlineTextSelection = TextSelection(range: inlineTextDraft.startIndex..<inlineTextDraft.endIndex) }
                      inlineTextFocused = true
                    }
                  }
                  .onChange(of: t.lines) { _, lines in
                    if !inlineTextFocused {
                      let joined = lines.joined(separator: "\n")
                      if inlineTextDraft != joined { inlineTextDraft = joined }
                    }
                  }
                  .onChange(of: inlineTextDraft) { _, now in
                    if now != t.lines.joined(separator: "\n") {
                      model.typeText(now)
                    }
                  }
                  .onChange(of: inlineTextFocused) { _, foc in
                    if !foc { model.endTyping() }
                  }
                  .onDisappear { model.endTyping() }
                if let tts = EditorHostRuntime.shared.inlineTextToSpeechSection(model: model, desktop: desktop, textID: t.token.id) {
                  tts
                }

                let selectedChars: Range<Int>? = {
                  guard let sel = inlineTextSelection,
                        case .selection(let r) = sel.indices,
                        !r.isEmpty,
                        r.lowerBound >= inlineTextDraft.startIndex,
                        r.upperBound <= inlineTextDraft.endIndex else { return nil }
                  let a = inlineTextDraft.distance(from: inlineTextDraft.startIndex, to: r.lowerBound)
                  let b = inlineTextDraft.distance(from: inlineTextDraft.startIndex, to: r.upperBound)
                  return a < b ? a..<b : nil
                }()

                if let chars = selectedChars {
                  Button {
                    model.endTyping()
                    let a = TimelineCut.joinedOffset(in: inlineTextDraft, chars.lowerBound)
                    let b = TimelineCut.joinedOffset(in: inlineTextDraft, chars.upperBound)
                    model.wordRange = a < b ? a..<b : nil
                    inlineTextFocused = false
                  } label: {
                    HStack(spacing: 5) {
                      Image(systemName: "paintbrush.pointed.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                      Text("Style Selected Words")
                        .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity)
                    .frame(height: 26)
                    .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
                  }
                  .buttonStyle(.plain)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                  HStack(spacing: 6) {
                    ForEach(TextStripItem.all) { item in
                      let active = isTextPresetOn(item, t)
                      Button { applyTextPreset(item) } label: {
                        ZStack {
                          RoundedRectangle(cornerRadius: 5)
                            .fill(MacTheme.windowBg)
                          switch item.kind {
                          case .none:
                            Text("Aa").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                              .overlay(Image(systemName: "line.diagonal").font(.system(size: 14)).foregroundStyle(MacTheme.textMuted))
                          case .label:
                            TextStylesPage.likeness(.label).scaleEffect(0.8)
                          case .outline:
                            TextStylesPage.likeness(.outline).scaleEffect(0.8)
                          case .shadow:
                            TextStylesPage.likeness(.shadow).scaleEffect(0.8)
                          case .look(let l):
                            if let img = textPresetPicture(item.id, l) {
                              Image(uiImage: img).resizable().scaledToFit().padding(4)
                            }
                          }
                        }
                        .frame(width: 44, height: 38)
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(active ? MacTheme.accent : Color.white.opacity(0.08), lineWidth: active ? 1.75 : 1))
                      }
                      .buttonStyle(.plain)
                    }
                  }
                  .padding(.vertical, 1)
                }
              }

              // 2. Basic Typography Controls (Font, Size, B/I/U, Case, Color, Opacity, Align, Spacing — Whole Text or Selected Words)
              let activeWordRange = model.wordRange
              let activeWordRun = activeWordRange.flatMap { model.cut.wordStyleOf(t, $0) }
              inspectorSection("Basic") {
                if let words = activeWordRange {
                  let fullJoined = t.lines.joined(separator: "\n")
                  let snippet: String = {
                    guard words.lowerBound >= 0, words.upperBound <= fullJoined.count, words.lowerBound < words.upperBound else { return "selection" }
                    let sIdx = fullJoined.index(fullJoined.startIndex, offsetBy: words.lowerBound)
                    let eIdx = fullJoined.index(fullJoined.startIndex, offsetBy: words.upperBound)
                    return String(fullJoined[sIdx..<eIdx]).replacingOccurrences(of: "\n", with: " ")
                  }()
                  HStack(spacing: 6) {
                    Image(systemName: "selection.pin.in.out")
                      .font(.system(size: 10.5, weight: .semibold))
                      .foregroundStyle(MacTheme.accentText)
                    Text("Styling “\(snippet)”")
                      .font(.system(size: 11, weight: .medium))
                      .foregroundStyle(MacTheme.textPrimary)
                      .lineLimit(1)
                    Spacer(minLength: 4)
                    Button {
                      model.wordRange = nil
                    } label: {
                      Text("Whole Text")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(MacTheme.accentText)
                        .padding(.horizontal, 7)
                        .frame(height: 20)
                        .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                  }
                  .padding(.horizontal, 8)
                  .padding(.vertical, 5)
                  .background(MacTheme.toggleWell, in: RoundedRectangle(cornerRadius: 5))
                  .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(MacTheme.accent.opacity(0.6), lineWidth: 1))
                }

                let currentFontName = activeWordRun?.font ?? t.font ?? Graphics.textFonts[0].name
                HStack {
                  Text("Font").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 76, alignment: .leading)
                  Button { showFontBrowser = true } label: {
                    dropdownLabel(currentFontName)
                  }
                  .buttonStyle(.plain)
                  .popover(isPresented: $showFontBrowser) {
                    VStack(spacing: 0) {
                      HStack {
                        Text("Fonts")
                          .font(.subheadline.weight(.semibold))
                          .foregroundStyle(VA.text)
                        Spacer()
                        Button("Done") { showFontBrowser = false }
                          .font(.subheadline.weight(.semibold))
                          .foregroundStyle(VA.gold)
                      }
                      .padding(.horizontal, 14).padding(.vertical, 10)
                      Rectangle().fill(VA.line).frame(height: 0.5)
                      TextFontGrid(model: model, current: currentFontName)
                    }
                    .frame(width: 420, height: 480)
                    .background(MacTheme.panelBg)
                  }
                }

                PlayheadReader(model: model) { _ in
                  let shown = model.cut.textShown(j, at: model.time) ?? t
                  if let words = activeWordRange {
                    let wordScale = model.cut.wordStyleOf(t, words)?.scale ?? 1
                    let wordSize = shown.size * wordScale
                    inspectorSliderRow("Font size",
                                    value: Binding(
                                      get: { wordSize },
                                      set: { v in
                                        model.styleLive { c, i in
                                          let whole = max(1, c.textShown(i, at: model.time)?.size ?? c.texts[i].size)
                                          c.styleWords(i, words) { $0.scale = min(5, max(0.2, v / whole)) }
                                        }
                                      }
                                    ),
                                    range: 16...300,
                                    formatted: "\(Int(wordSize.rounded()))",
                                    onCommit: { model.endStyleLive("Size") })
                  } else if t.caption == true, desktop.captionApplyAll {
                    // Apply to all captions on a typed caption: the size goes to every caption (the spoken ones too,
                    // when the edit has them: a size of theirs is never written for an edit without them)
                    let wide = max(0.01, Double(model.frameSize.width) / 1080.0)
                    let speech = model.cut.captionEdits.on
                    inspectorSliderRow("Font size",
                                    value: Binding(
                                      get: { shown.size },
                                      set: { v in
                                        if speech {
                                          captionSizeDrag = v / wide
                                          model.lookCaptions([], size: v / wide, all: true, editing: true)
                                        } else {
                                          model.styleLive { c, _ in c.setScriptCaptionLook(size: v) }
                                        }
                                      }
                                    ),
                                    range: TimelineCut.textSliderSizes,
                                    formatted: "\(Int(shown.size.rounded()))",
                                    onCommit: {
                                      guard speech else { model.endStyleLive("Size"); return }
                                      guard let finalVal = captionSizeDrag else { return }
                                      captionSizeDrag = nil
                                      model.lookCaptions([], size: finalVal, all: true)
                                    })
                  } else {
                    let sizeBounds: ClosedRange<Double> = model.panelTextHasKeyframes
                      ? TimelineCut.keyframedTextSizes.lowerBound...TimelineCut.textSliderSizes.upperBound
                      : TimelineCut.textSliderSizes
                    inspectorSliderRow("Font size",
                                    value: Binding(get: { shown.size }, set: { v in model.styleLive { $0.setTextSize($1, v, at: model.time) } }),
                                    range: sizeBounds,
                                    formatted: "\(Int(shown.size.rounded()))",
                                    keyframeable: true,
                                    onCommit: { model.endStyleLive("Size") })
                  }
                }

                // B / I / U + Case (AA / aa / Aa)
                HStack(spacing: 4) {
                  Text("Style").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 62, alignment: .leading)
                  ForEach([("B", "bold", "Bold"), ("I", "italic", "Italic"), ("U", "underline", "Underline")], id: \.1) { mark, key, title in
                    let wholeOn = key == "bold" ? typo.bold == true : key == "italic" ? typo.italic == true : typo.underline == true
                    let wordOn = key == "bold" ? activeWordRun?.bold : key == "italic" ? activeWordRun?.italic : activeWordRun?.underline
                    let on = activeWordRange == nil ? wholeOn : (wordOn ?? wholeOn)
                    Button {
                      if let words = activeWordRange {
                        model.styleText(title) { c, i in
                          c.styleWords(i, words) { r in
                            switch key {
                            case "bold": r.bold = !on
                            case "italic": r.italic = !on
                            default: r.underline = !on
                            }
                          }
                        }
                      } else {
                        model.styleText(title) { c, i in
                          c.setTypography(i) { ty in
                            switch key {
                            case "bold": ty.bold = on ? nil : true
                            case "italic": ty.italic = on ? nil : true
                            default: ty.underline = on ? nil : true
                            }
                          }
                        }
                      }
                    } label: {
                      Text(mark)
                        .font(.system(size: 11.5, weight: key == "bold" ? .bold : .semibold))
                        .italic(key == "italic")
                        .underline(key == "underline")
                        .foregroundStyle(on ? MacTheme.accentText : MacTheme.textPrimary)
                        .frame(maxWidth: .infinity).frame(height: 24)
                        .background(on ? MacTheme.toggleWell : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(on ? MacTheme.accent.opacity(0.85) : Color.clear, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help(title)
                  }

                  Rectangle().fill(MacTheme.subtleLine).frame(width: 1, height: 16).padding(.horizontal, 1)

                  ForEach([("AA", "upper", "Uppercase"), ("aa", "lower", "Lowercase"), ("Aa", "title", "Title Case")], id: \.1) { mark, kind, title in
                    Button {
                      model.styleText("Case") { $0.setTextCase($1, kind, range: activeWordRange) }
                      model.retypedFromCase()
                      if model.cut.texts.indices.contains(j) {
                        inlineTextDraft = model.cut.texts[j].lines.joined(separator: "\n")
                      }
                    } label: {
                      Text(mark)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(MacTheme.textSecondary)
                        .frame(maxWidth: .infinity).frame(height: 24)
                        .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                    .help(title)
                  }
                }

                // Text Fill Color (ColorPicker + Eyedropper + Hex + Swatches — Whole Text or Selected Words)
                let wholeFillHex = t.look == nil ? (t.color ?? "#ffffff") : (look.fill ?? "#ffffff")
                let textFillHex = activeWordRun?.color ?? wholeFillHex
                textColorPaletteRow(label: "Color", undoName: "Color", currentHex: textFillHex) { c, i, hex in
                  if let words = activeWordRange {
                    c.styleWords(i, words) { $0.color = hex }
                  } else if c.texts[i].look == nil {
                    c.setTextColor(i, hex.lowercased() == "#ffffff" ? nil : hex)
                  } else {
                    c.changeTextLook(i) { $0.fill = hex }
                  }
                }

                PlayheadReader(model: model) { _ in
                  let shown = model.cut.textShown(j, at: model.time) ?? t
                  inspectorSliderRow("Opacity",
                                  value: Binding(get: { shown.opacity ?? 1 }, set: { v in model.styleLive { $0.setTextOpacity($1, v, at: model.time) } }),
                                  range: 0...1,
                                  displayScale: 100,
                                  formatted: "\(Int(((shown.opacity ?? 1) * 100).rounded()))%",
                                  keyframeable: true,
                                  onCommit: { model.endStyleLive("Opacity") })
                }

                let curFillOpacity = activeWordRange != nil ? (activeWordRun?.fillOpacity ?? 1) : (look.fillOpacity ?? 1)
                inspectorSliderRow("Fill",
                                value: Binding(get: { curFillOpacity }, set: { v in
                                  if let words = activeWordRange {
                                    model.styleLive { c, i in c.styleWords(i, words) { $0.fillOpacity = v >= 0.995 ? nil : v } }
                                  } else {
                                    model.styleLive { $0.changeTextLook($1) { $0.fillOpacity = v >= 0.995 ? nil : v } }
                                  }
                                }),
                                range: 0...1,
                                displayScale: 100,
                                formatted: "\(Int((curFillOpacity * 100).rounded()))%",
                                onCommit: { model.endStyleLive("Fill") })

                textBlendRow(t)

                HStack(spacing: 6) {
                  Text("Align").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 62, alignment: .leading)
                  ForEach([("left", "text.alignleft", "Align Left"),
                           ("center", "text.aligncenter", "Align Center"),
                           ("right", "text.alignright", "Align Right")], id: \.0) { val, icon, tip in
                    let on = (t.align ?? "center") == val
                    Button {
                      model.styleText("Alignment") { $0.setTextAlign($1, val == "center" ? nil : val) }
                    } label: {
                      Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(on ? MacTheme.accentText : MacTheme.textSecondary)
                        .frame(maxWidth: .infinity).frame(height: 24)
                        .background(on ? MacTheme.toggleWell : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(on ? MacTheme.accent.opacity(0.85) : Color.clear, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .help(tip)
                  }
                }

                inspectorSliderRow("Character",
                                value: Binding(get: { typo.spacing ?? 0 }, set: { v in
                                  let r = v.rounded()
                                  model.styleLive { $0.setTypography($1) { $0.spacing = r == 0 ? nil : r } }
                                }),
                                range: -10...100,
                                formatted: "\(Int((typo.spacing ?? 0).rounded()))",
                                onCommit: { model.endStyleLive("Spacing") })

                inspectorSliderRow("Line",
                                value: Binding(get: { typo.lineSpacing ?? 0 }, set: { v in
                                  let r = v.rounded()
                                  model.styleLive { $0.setTypography($1) { $0.lineSpacing = r == 0 ? nil : r } }
                                }),
                                range: -10...100,
                                formatted: "\(Int((typo.lineSpacing ?? 0).rounded()))",
                                onCommit: { model.endStyleLive("Spacing") })
              }

              inlineLayerTransformSection(
                layerID: "\(j)",
                sizeRange: TimelineCut.textSizes,
                sizeAsPercent: false,
                scaleReferenceSize: max(1, model.newTextSize),
                extraTransformRow: {
                  VStack(spacing: 6) {
                    inlineLayerOrderRow()
                    toolButton("Place Behind Subject", icon: "person.crop.rectangle.stack") {
                      Task { await model.placeSelectedTextBehindSubject() }
                    }
                    .disabled(model.cut.pieces.isEmpty)
                    .help("Duplicates the main clip behind this text with Auto Remove BG so the subject appears in front")
                  }
                }
              )

              // 4. Collapsible [✓] Stroke
              let strokeOn = look.outline != nil
              inspectorSection("Stroke", toggle: Binding(
                get: { strokeOn },
                set: { on in
                  if on {
                    model.styleText("Stroke") { $0.changeTextLook($1) { $0.outline = $0.outline ?? 0.09; $0.outlineColor = $0.outlineColor ?? "#000000" } }
                  } else {
                    model.styleText("Stroke") { $0.changeTextLook($1) { $0.outline = nil; $0.outlineColor = nil; $0.outline2 = nil; $0.outline2Color = nil } }
                  }
                }
              )) {
                if strokeOn {
                  textColorPaletteRow(label: "Color", undoName: "Stroke", currentHex: look.outlineColor ?? "#000000") { c, i, hex in
                    c.changeTextLook(i) { $0.outline = $0.outline ?? 0.09; $0.outlineColor = hex }
                  }
                  inspectorSliderRow("Thickness",
                                  value: Binding(get: { (look.outline ?? 0.09) * 100 }, set: { v in
                                    model.styleLive { $0.changeTextLook($1) { $0.outline = v / 100 } }
                                  }),
                                  range: 1...40,
                                  formatted: "\(Int(((look.outline ?? 0.09) * 100).rounded()))",
                                  onCommit: { model.endStyleLive("Stroke") })
                }
              }

              // 5. Collapsible [✓] Background
              let bgOn = look.box != nil
              inspectorSection("Background", toggle: Binding(
                get: { bgOn },
                set: { on in
                  if on {
                    model.styleText("Background") {
                      $0.changeTextLook($1) {
                        $0.box = $0.box ?? "#000000"
                        $0.boxRadius = $0.boxRadius ?? 0.2
                        $0.boxPad = $0.boxPad ?? [0.3, 0.1]
                        $0.boxEach = nil; $0.boxColors = nil; $0.boxPicture = nil
                      }
                    }
                  } else {
                    model.styleText("Background") {
                      $0.changeTextLook($1) { $0.box = nil; $0.boxRadius = nil; $0.boxPad = nil; $0.boxEach = nil; $0.boxColors = nil; $0.boxPicture = nil }
                    }
                  }
                }
              )) {
                if bgOn {
                  textColorPaletteRow(label: "Color", undoName: "Background", currentHex: look.box ?? "#000000") { c, i, hex in
                    c.changeTextLook(i) {
                      $0.box = hex; $0.boxRadius = $0.boxRadius ?? 0.2; $0.boxPad = $0.boxPad ?? [0.3, 0.1]
                      $0.boxEach = nil; $0.boxColors = nil; $0.boxPicture = nil
                    }
                  }
                  inspectorSliderRow("Roundness",
                                  value: Binding(get: { (look.boxRadius ?? 0) * 100 }, set: { v in
                                    model.styleLive { $0.changeTextLook($1) { $0.boxRadius = v / 100 } }
                                  }),
                                  range: 0...100,
                                  formatted: "\(Int(((look.boxRadius ?? 0) * 100).rounded()))",
                                  onCommit: { model.endStyleLive("Background") })
                  inspectorSliderRow("Padding",
                                  value: Binding(get: { (look.boxPad?.first ?? 0.3) * 100 }, set: { v in
                                    model.styleLive { $0.changeTextLook($1) { $0.boxPad = [v / 100, v / 300] } }
                                  }),
                                  range: 0...100,
                                  formatted: "\(Int(((look.boxPad?.first ?? 0.3) * 100).rounded()))",
                                  onCommit: { model.endStyleLive("Background") })
                }
              }

              // 6. Collapsible [✓] Glow
              let glowOn = look.glow != nil
              inspectorSection("Glow", toggle: Binding(
                get: { glowOn },
                set: { on in
                  if on {
                    model.styleText("Glow") { $0.changeTextLook($1) { $0.glow = $0.glow ?? 0.35; $0.glowColor = $0.glowColor ?? "#ffffff" } }
                  } else {
                    model.styleText("Glow") { $0.changeTextLook($1) { $0.glow = nil; $0.glowColor = nil; $0.glowStyle = nil } }
                  }
                }
              )) {
                if glowOn {
                  HStack(spacing: 6) {
                    Text("Style").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 62, alignment: .leading)
                    optionPill("Soft", active: look.glowStyle != Cover.Look.glowRays) {
                      model.styleText("Glow") { $0.changeTextLook($1) { $0.glowStyle = nil } }
                    }
                    optionPill("Rays", active: look.glowStyle == Cover.Look.glowRays) {
                      model.styleText("Glow") { $0.changeTextLook($1) { $0.glowStyle = Cover.Look.glowRays } }
                    }
                  }
                  textColorPaletteRow(label: "Color", undoName: "Glow", currentHex: look.glowColor ?? "#ffffff") { c, i, hex in
                    c.changeTextLook(i) { $0.glow = $0.glow ?? 0.35; $0.glowColor = hex }
                  }
                  inspectorSliderRow("Intensity",
                                  value: Binding(get: { (look.glow ?? 0.35) * 100 }, set: { v in
                                    model.styleLive { $0.changeTextLook($1) { $0.glow = v / 100 } }
                                  }),
                                  range: 5...120,
                                  formatted: "\(Int(((look.glow ?? 0.35) * 100).rounded()))",
                                  onCommit: { model.endStyleLive("Glow") })
                }
              }

              // 7. Collapsible [✓] Shadow
              let shadowVec = look.shadow
              let shadowOn = shadowVec != nil
              inspectorSection("Shadow", toggle: Binding(
                get: { shadowOn },
                set: { on in
                  if on {
                    model.styleText("Shadow") { $0.changeTextLook($1) { $0.shadow = $0.shadow ?? [0, 0.05, 0.12]; $0.shadowColor = $0.shadowColor ?? "#000000" } }
                  } else {
                    model.styleText("Shadow") { $0.changeTextLook($1) { $0.shadow = nil; $0.shadowColor = nil } }
                  }
                }
              )) {
                if let s = shadowVec, s.count >= 3 {
                  textColorPaletteRow(label: "Color", undoName: "Shadow", currentHex: look.shadowColor.map { String($0.prefix(7)) } ?? "#000000") { c, i, hex in
                    c.changeTextLook(i) { $0.shadow = $0.shadow ?? [0, 0.05, 0.12]; $0.shadowColor = hex }
                  }
                  inspectorSliderRow("Blur",
                                  value: Binding(get: { s[2] * 100 }, set: { v in
                                    model.styleLive { $0.changeTextLook($1) { $0.shadow = [s[0], s[1], v / 100] } }
                                  }),
                                  range: 0...60,
                                  formatted: "\(Int((s[2] * 100).rounded()))",
                                  onCommit: { model.endStyleLive("Shadow") })
                  inspectorSliderRow("Distance",
                                  value: Binding(get: { s[1] * 100 }, set: { v in
                                    model.styleLive { $0.changeTextLook($1) { $0.shadow = [s[0], v / 100, s[2]] } }
                                  }),
                                  range: 0...40,
                                  formatted: "\(Int((s[1] * 100).rounded()))",
                                  onCommit: { model.endStyleLive("Shadow") })
                  inspectorSliderRow("X Offset",
                                  value: Binding(get: { s[0] * 100 }, set: { v in
                                    model.styleLive { $0.changeTextLook($1) { $0.shadow = [v / 100, s[1], s[2]] } }
                                  }),
                                  range: -40...40,
                                  formatted: "\(Int((s[0] * 100).rounded()))",
                                  onCommit: { model.endStyleLive("Shadow") })
                }
              }

              // 8. Collapsible [✓] Curve
              let curveDeg = typo.curve ?? 0
              let curveOn = curveDeg != 0
              inspectorSection("Curve", toggle: Binding(
                get: { curveOn },
                set: { on in
                  guard !hasBoldItalicUnderline else { return }
                  model.styleText("Curve") { $0.setTypography($1) { $0.curve = on ? 70 : nil } }
                }
              )) {
                if hasBoldItalicUnderline {
                  Text("Turn off Bold, Italic, and Underline to curve text.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(MacTheme.textMuted)
                } else if curveOn {
                  inspectorSliderRow("Bend",
                                  value: Binding(get: { curveDeg }, set: { v in
                                    let r = v.rounded()
                                    model.styleLive { $0.setTypography($1) { $0.curve = r == 0 ? 1 : r } }
                                  }),
                                  range: -360...360,
                                  formatted: "\(Int(curveDeg.rounded()))°",
                                  onCommit: { model.endStyleLive("Curve") })
                }
              }
            }
          }

        case .presets:
          MacTextPresetsInspectorPane(model: model)

        case .bubble:
          MacTextBubblesInspectorPane(model: model)

        case .effects:
          MacTextEffectsBrowserGrid(model: model)
            .padding(.horizontal, 10)
            .padding(.top, 8)

        case .templates:
          MacTextTemplatesBrowserGrid(model: model)
            .padding(.horizontal, 8)
            .padding(.top, 6)
        }

      case .animation:
        desktopTextAnimationPane(item: t)
      }
    }
  }

  private func textBlendRow(_ t: TimelineCut.TextItem) -> some View {
    let activeTextBlend = t.blend.flatMap(EditDocument.OverlayBlend.init(rawValue:))
    return HStack {
      Text("Blend").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 62, alignment: .leading)
      Menu {
        Button { model.styleText("Blend") { $0.setTextBlend($1, nil) } } label: {
          if activeTextBlend == nil { Label("Normal", systemImage: "checkmark") } else { Text("Normal") }
        }
        ForEach(EditDocument.OverlayBlend.allCases, id: \.self) { mode in
          Button { model.styleText("Blend") { $0.setTextBlend($1, mode) } } label: {
            if activeTextBlend == mode { Label(mode.title, systemImage: "checkmark") } else { Text(mode.title) }
          }
        }
      } label: {
        dropdownLabel(activeTextBlend?.title ?? "Normal")
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
    }
  }

  @ViewBuilder private func desktopTextAnimationPane(item t: TimelineCut.TextItem) -> some View {
    let slot = desktop.textAnimSlot
    let pageSlot: TextAnimationsPage.Slot = slot == .enter ? .enter : slot == .exit ? .exit : .loop
    let kinds = slot == .loop ? TextAnimations.loops : TextAnimations.moves
    let motion: EditDocument.TextMotion? = {
      switch slot {
      case .enter: return t.enter
      case .exit: return t.exit
      case .loop: return t.loop
      }
    }()

    VStack(spacing: 0) {
      subTabStrip(items: MacAnimSlot.allCases, active: slot, title: \.title) { desktop.textAnimSlot = $0 }

      ScrollView(.vertical) {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
          Button {
            applyDesktopTextAnim(kind: nil, slot: slot, item: t, current: motion)
          } label: {
            desktopMotionCard(title: "None", active: motion == nil || motion == .off) {
              Image(systemName: "circle.slash")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(MacTheme.textMuted)
            }
          }
          .buttonStyle(.plain)

          ForEach(Array(kinds.enumerated()), id: \.element.id) { n, k in
            let title = TextAnimations.name(k, out: slot == .exit)
            let active = motion?.kind == k.id
            Button {
              applyDesktopTextAnim(kind: k.id, slot: slot, item: t, current: motion)
            } label: {
              desktopMotionCard(title: title, active: active) {
                TextAnimationLoop(kind: k.id, slot: pageSlot, phase: Double(n) * 0.11)
              }
            }
            .buttonStyle(.plain)
          }
        }
        .padding(12)
      }

      if let m = motion, m != .off {
        let longest = min(TextAnimations.longest, max(0.1, t.length))
        let val = slot == .loop ? (m.speed ?? 1) : min(longest, m.dur ?? TextAnimations.defaultDuration)
        VStack(spacing: 0) {
          Rectangle().fill(MacTheme.hairline).frame(height: 1)
          inspectorSliderRow(
            slot == .loop ? "Speed" : "Duration",
            value: Binding(
              get: { val },
              set: { v in
                model.styleLive { c, i in
                  switch slot {
                  case .enter: c.setTextMotion(i, enter: .init(kind: m.kind, dur: v))
                  case .exit: c.setTextMotion(i, exit: .init(kind: m.kind, dur: v))
                  case .loop: c.setTextMotion(i, loop: .init(kind: m.kind, speed: v))
                  }
                }
              }
            ),
            range: slot == .loop ? 0.25...3.0 : 0.1...max(0.11, longest),
            formatted: slot == .loop ? String(format: "%.1f×", val) : String(format: "%.1fs", val),
            onCommit: {
              model.endStyleLive("Animation")
              model.playTextOnce(pageSlot)
            }
          )
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .background(MacTheme.headerBg)
        }
      }
    }
  }

  private func applyDesktopTextAnim(kind: String?, slot: MacAnimSlot, item t: TimelineCut.TextItem, current: EditDocument.TextMotion?) {
    let other = slot == .enter ? t.exit : slot == .exit ? t.enter : nil
    func length(_ k: String) -> Double {
      k == current?.kind
        ? (current?.dur ?? TextAnimations.defaultDuration)
        : TextAnimations.startLength(k, out: slot == .exit, textLength: t.length, delay: t.delay ?? 0, beside: other)
    }
    let pageSlot: TextAnimationsPage.Slot = slot == .enter ? .enter : slot == .exit ? .exit : .loop
    // Apply to all captions on a typed caption: the pick goes to every caption (the spoken ones too, when it is one
    // they can take; a text's own, Wave and the like, to the typed ones: animateScriptCaptionsEverywhere)
    if t.caption == true, desktop.captionApplyAll {
      var picked: EditDocument.TextMotion?
      if let kind { picked = slot == .loop ? EditDocument.TextMotion(kind: kind, speed: 1) : EditDocument.TextMotion(kind: kind, dur: length(kind)) }
      model.animateScriptCaptionsEverywhere(pageSlot, picked)
      if kind != nil { model.playTextOnce(pageSlot) }
      return
    }
    model.styleText("Animation") { c, i in
      switch slot {
      case .enter: c.setTextMotion(i, enter: kind.map { .init(kind: $0, dur: length($0)) } ?? .off)
      case .exit: c.setTextMotion(i, exit: kind.map { .init(kind: $0, dur: length($0)) } ?? .off)
      case .loop: c.setTextMotion(i, loop: kind.map { .init(kind: $0, speed: 1) } ?? .some(nil))
      }
    }
    if kind != nil { model.playTextOnce(pageSlot) }
  }

  // MARK: - Caption Inspector (4-Tab Desktop Hierarchy: Captions | Text | Templates | Animation)

  private func captionInspector(line: TimelineCaption) -> some View {
    let multi = Array(model.multiCaptions)
    let keys: [String] = multi.isEmpty ? [line.key] : (multi.contains(line.key) ? multi : [line.key] + multi)
    return VStack(spacing: 0) {
      VStack(spacing: 0) {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 14) {
            ForEach(MacCaptionTopTab.allCases) { tab in
              let on = desktop.captionTopTab == tab
              Button { desktop.captionTopTab = tab } label: {
                VStack(spacing: 0) {
                  Spacer(minLength: 0)
                  Text(tab.title)
                    .font(.system(size: 12, weight: on ? .semibold : .regular))
                    .foregroundStyle(on ? MacTheme.accentText : MacTheme.textSecondary)
                  Spacer(minLength: 0)
                  Rectangle().fill(on ? MacTheme.accent : Color.clear).frame(height: 2)
                }
                .frame(height: MacTheme.headerHeight)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, 14)
        }
        .frame(height: MacTheme.headerHeight)
        .background(MacTheme.headerBg)
        Rectangle().fill(MacTheme.hairline).frame(height: 1)
      }

      switch desktop.captionTopTab {
      case .captions:
        desktopCaptionsListTab(selectedItem: .speech(line))

      case .text:
        desktopCaptionTextTab(line: line, keys: keys)

      case .templates:
        desktopCaptionTemplatesTab(line: line, keys: keys)

      case .animation:
        desktopCaptionAnimationTab(line: line, keys: keys)
      }
    }
  }

  /// Inspector for a script/split/SRT caption (`cut.texts[index].caption == true`) keeping the unified Captions batch list
  /// open across consecutive splits while still giving full Text/Templates/Animation styling controls.
  private func scriptCaptionInspector(index j: Int, item: TimelineCut.TextItem) -> some View {
    VStack(spacing: 0) {
      VStack(spacing: 0) {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 14) {
            ForEach(MacCaptionTopTab.allCases) { tab in
              let on = desktop.captionTopTab == tab
              Button { desktop.captionTopTab = tab } label: {
                VStack(spacing: 0) {
                  Spacer(minLength: 0)
                  Text(tab.title)
                    .font(.system(size: 12, weight: on ? .semibold : .regular))
                    .foregroundStyle(on ? MacTheme.accentText : MacTheme.textSecondary)
                  Spacer(minLength: 0)
                  Rectangle().fill(on ? MacTheme.accent : Color.clear).frame(height: 2)
                }
                .frame(height: MacTheme.headerHeight)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, 14)
        }
        .frame(height: MacTheme.headerHeight)
        .background(MacTheme.headerBg)
        Rectangle().fill(MacTheme.hairline).frame(height: 1)
      }

      switch desktop.captionTopTab {
      case .captions:
        desktopCaptionsListTab(selectedItem: .script(index: j, item: item))
      case .text:
        desktopApplyToAllCaptionsBanner()
        textInspector(index: j, item: item, overrideTopTab: .text, hideTopBar: true)
      case .templates:
        textInspector(index: j, item: item, overrideTopTab: .text, overrideSubTab: .templates, hideTopBar: true)
      case .animation:
        desktopApplyToAllCaptionsBanner()
        textInspector(index: j, item: item, overrideTopTab: .animation, hideTopBar: true)
      }
    }
  }

  @ViewBuilder private func desktopApplyToAllCaptionsBanner() -> some View {
    Button { desktop.captionApplyAll.toggle() } label: {
      HStack(spacing: 6) {
        Image(systemName: desktop.captionApplyAll ? "checkmark.square.fill" : "square")
          .font(.system(size: 12.5))
          .foregroundStyle(desktop.captionApplyAll ? MacTheme.accentText : MacTheme.textMuted)
        Text("Apply to all captions")
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(MacTheme.textPrimary)
        Spacer()
        if !desktop.captionApplyAll && model.multiCaptions.count > 1 {
          Text("\(model.multiCaptions.count) selected")
            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(MacTheme.accentText)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(MacTheme.accent.opacity(0.14), in: Capsule())
        }
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 8)
      .background(MacTheme.headerBg.opacity(0.55))
    }
    .buttonStyle(.plain)
    Rectangle().fill(MacTheme.subtleLine).frame(height: 1)
  }

  private func flushCaptionDraft() {
    guard let target = captionDraftItem else { return }
    let trimmed = captionTextDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    switch target {
    case .speech(let line):
      if trimmed != line.text {
        model.editCaption(line, trimmed)
        if let refreshed = model.captionLines.first(where: { $0.key == line.key }) {
          captionDraftItem = .speech(refreshed)
          captionTextDraft = refreshed.text
        }
      }
    case .script(let idx, let item):
      let currentText = item.lines.joined(separator: " ")
      if trimmed != currentText {
        model.editScriptCaption(idx, trimmed)
        if model.cut.texts.indices.contains(idx), model.cut.texts[idx].caption == true {
          let refreshed = model.cut.texts[idx]
          captionDraftItem = .script(index: idx, item: refreshed)
          captionTextDraft = refreshed.lines.joined(separator: " ")
        }
      }
    }
  }

  private func syncCaptionDraft(to item: TimelineEditorModel.DesktopCaptionItem) {
    flushCaptionDraft()
    let latest = model.unifiedCaptionItems.first(where: { $0.id == item.id }) ?? item
    captionDraftItem = latest
    captionTextDraft = latest.text
  }

  @ViewBuilder private func desktopCaptionsListTab(selectedItem: TimelineEditorModel.DesktopCaptionItem) -> some View {
    let items = model.unifiedCaptionItems
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        Text("Captions (\(items.count))")
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(MacTheme.textSecondary)
        Spacer()
        Text("Press Return mid-line to split")
          .font(.system(size: 9.5))
          .foregroundStyle(MacTheme.textMuted)
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .background(MacTheme.headerBg.opacity(0.45))
      Rectangle().fill(MacTheme.subtleLine).frame(height: 1)

      if model.captionsAudioEditedSinceSync {
        HStack(spacing: 6) {
          Image(systemName: "waveform.badge.exclamationmark")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MacTheme.accentText)
          Text("Audio edited — Re-sync Captions")
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(MacTheme.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
          Spacer(minLength: 4)
          Button {
            guard !resyncingCaptions else { return }
            resyncingCaptions = true
            Task {
              defer { resyncingCaptions = false }
              _ = await model.resyncCaptions()
            }
          } label: {
            Text(resyncingCaptions ? "Syncing…" : "Re-sync")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(MacTheme.accentForeground)
              .padding(.horizontal, 8).frame(height: 22)
              .background(MacTheme.accent, in: Capsule())
          }
          .buttonStyle(.plain)
          .disabled(resyncingCaptions)
          Button {
            model.dismissCaptionResyncBanner()
          } label: {
            Image(systemName: "xmark")
              .font(.system(size: 9.5, weight: .semibold))
              .foregroundStyle(MacTheme.textMuted)
              .frame(width: 18, height: 18)
          }
          .buttonStyle(.plain)
          .help("Dismiss re-sync notice")
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(MacTheme.accent.opacity(0.12))
        Rectangle().fill(MacTheme.subtleLine).frame(height: 1)
      }

      ScrollViewReader { proxy in
        ScrollView(.vertical) {
          LazyVStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { rowIdx, item in
              let isSel = item.id == selectedItem.id
              HStack(alignment: .top, spacing: 6) {
                Button {
                  selectCaptionListItem(item)
                } label: {
                  VStack(alignment: .leading, spacing: 1) {
                    Text("\(rowIdx + 1)")
                      .font(.system(size: 10, weight: .bold).monospacedDigit())
                      .foregroundStyle(isSel ? MacTheme.accentText : MacTheme.textSecondary)
                    Text(TimelineEditor.clock(item.start))
                      .font(.system(size: 8.5, weight: .medium).monospacedDigit())
                      .foregroundStyle(MacTheme.textSecondary)
                  }
                  .padding(.top, 4)
                  .frame(width: 34, alignment: .leading)
                }
                .buttonStyle(.plain)

                if isSel {
                  TextField("Caption", text: $captionTextDraft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(MacTheme.textPrimary)
                    .tint(MacTheme.accent)
                    .lineLimit(1...4)
                    .padding(6)
                    .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(captionLineFocused ? MacTheme.accent : MacTheme.accent.opacity(0.45), lineWidth: 1))
                    .focused($captionLineFocused)
                    .onAppear { syncCaptionDraft(to: item) }
                    .onChange(of: selectedItem.id) { _, _ in syncCaptionDraft(to: selectedItem) }
                    .onChange(of: captionTextDraft) { _, val in
                      if let nl = val.firstIndex(where: \.isNewline) {
                        let before = String(val[..<nl]).trimmingCharacters(in: .whitespacesAndNewlines)
                        let after = String(val[val.index(after: nl)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !before.isEmpty && !after.isEmpty {
                          captionDraftItem = nil
                          let newIdx: Int?
                          switch item {
                          case .speech(let line):
                            newIdx = model.splitCaptionCue(line, first: before, second: after)
                          case .script(let idx, _):
                            newIdx = model.splitScriptCaptionCue(idx, first: before, second: after)
                          }
                          if let newIdx, model.cut.texts.indices.contains(newIdx) {
                            let created = model.cut.texts[newIdx]
                            captionDraftItem = .script(index: newIdx, item: created)
                            captionTextDraft = created.lines.joined(separator: " ")
                            DispatchQueue.main.async {
                              captionLineFocused = true
                            }
                          }
                        } else {
                          captionTextDraft = val.replacingOccurrences(of: "\n", with: " ")
                        }
                      }
                    }
                    .onChange(of: item.text) { _, txt in
                      if !captionLineFocused || captionDraftItem == nil {
                        captionDraftItem = item
                        if captionTextDraft != txt { captionTextDraft = txt }
                      }
                    }
                    .onSubmit { flushCaptionDraft() }
                    .onChange(of: captionLineFocused) { _, foc in
                      if !foc { flushCaptionDraft() }
                    }
                    .onDisappear { flushCaptionDraft() }
                } else {
                  Text(item.text)
                    .font(.system(size: 11.5))
                    .foregroundStyle(MacTheme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .onTapGesture {
                      selectCaptionListItem(item)
                    }
                }

                // Inline per-row actions: destructive Delete sits in an ellipsis menu so + is never 3pt from instant delete.
                let addCueAfter = {
                  flushCaptionDraft()
                  let newIdx: Int?
                  switch item {
                  case .speech(let line):
                    newIdx = model.addCaptionCueAfter(line)
                  case .script(_, let txt):
                    newIdx = model.addCaptionCueAfterTime(txt.to, fontSize: txt.size, bottomY: txt.top)
                  }
                  if let newIdx, model.cut.texts.indices.contains(newIdx) {
                    let created = model.cut.texts[newIdx]
                    captionDraftItem = .script(index: newIdx, item: created)
                    captionTextDraft = created.lines.joined(separator: " ")
                    DispatchQueue.main.async { captionLineFocused = true }
                  }
                }
                let deleteCue = {
                  captionLineFocused = false
                  captionDraftItem = nil
                  switch item {
                  case .speech(let line): model.deleteCaptions([line.key])
                  case .script(let idx, _): model.deleteScriptCaption(idx)
                  }
                  if let nextIdx = model.selectedText, model.cut.texts.indices.contains(nextIdx), model.cut.texts[nextIdx].caption == true {
                    let nextItem = TimelineEditorModel.DesktopCaptionItem.script(index: nextIdx, item: model.cut.texts[nextIdx])
                    captionDraftItem = nextItem
                    captionTextDraft = nextItem.text
                  } else if let nextKey = model.selectedCaption, let nextLine = model.captionLines.first(where: { $0.key == nextKey }) {
                    let nextItem = TimelineEditorModel.DesktopCaptionItem.speech(nextLine)
                    captionDraftItem = nextItem
                    captionTextDraft = nextItem.text
                  }
                }
                HStack(spacing: 6) {
                  Button(action: addCueAfter) {
                    Image(systemName: "plus")
                      .font(.system(size: 10, weight: .bold))
                      .foregroundStyle(isSel ? MacTheme.textPrimary : MacTheme.textMuted)
                      .frame(width: 22, height: 22)
                      .background(isSel ? MacTheme.controlBg : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                  }
                  .buttonStyle(.plain)
                  .help("Add caption cue after this line")

                  Menu {
                    Button("Add Cue After", systemImage: "plus", action: addCueAfter)
                    Divider()
                    Button("Delete Caption", systemImage: "trash", role: .destructive, action: deleteCue)
                  } label: {
                    Image(systemName: "ellipsis")
                      .font(.system(size: 10, weight: .semibold))
                      .foregroundStyle(isSel ? MacTheme.textPrimary : MacTheme.textMuted)
                      .frame(width: 22, height: 22)
                      .background(isSel ? MacTheme.controlBg : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                  }
                  .menuStyle(.button)
                  .buttonStyle(.plain)
                  .help("More caption actions")
                }
                .padding(.top, 3)
              }
              .padding(.horizontal, 10)
              .padding(.vertical, 7)
              .background(isSel ? MacTheme.accent.opacity(0.10) : Color.clear)
              .overlay(alignment: .bottom) {
                Rectangle().fill(MacTheme.subtleLine).frame(height: 1)
              }
              .id(item.id)
            }
          }
        }
        .onAppear { proxy.scrollTo(selectedItem.id, anchor: .center) }
        .onChange(of: selectedItem.id) { _, id in
          withAnimation(.easeInOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) }
        }
      }

      if captionFindOpen {
        VStack(spacing: 6) {
          HStack(spacing: 6) {
            TextField("Find text…", text: $captionFindQuery)
              .textFieldStyle(.plain)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .font(.system(size: 11))
              .foregroundStyle(MacTheme.textPrimary)
              .padding(.horizontal, 7).frame(height: 24)
              .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 4))
            TextField("Replace with…", text: $captionReplaceText)
              .textFieldStyle(.plain)
              .textInputAutocapitalization(.never)
              .autocorrectionDisabled()
              .font(.system(size: 11))
              .foregroundStyle(MacTheme.textPrimary)
              .padding(.horizontal, 7).frame(height: 24)
              .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 4))
          }
          HStack(spacing: 6) {
            Spacer()
            Button("Close") { captionFindOpen = false }
              .font(.system(size: 10.5))
              .foregroundStyle(MacTheme.textMuted)
              .buttonStyle(.plain)
            Button("Replace All") {
              flushCaptionDraft()
              _ = model.findAndReplaceCaptions(find: captionFindQuery, replace: captionReplaceText)
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(MacTheme.accentForeground)
            .padding(.horizontal, 9).frame(height: 22)
            .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 4))
            .buttonStyle(.plain)
            .disabled(captionFindQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(MacTheme.headerBg.opacity(0.85))
        Rectangle().fill(MacTheme.hairline).frame(height: 1)
      }

      HStack(spacing: 6) {
        footerButton("Import .srt", icon: "square.and.arrow.down", action: actions.importSubtitles)
        footerButton("Export .srt", icon: "square.and.arrow.up", action: actions.exportSubtitles)
        Spacer()
        footerButton("Find & Replace", icon: "magnifyingglass") { captionFindOpen.toggle() }
      }
      .padding(.horizontal, 12)
      .frame(height: 42)
      .background(MacTheme.headerBg)
    }
  }

  private func selectCaptionListItem(_ item: TimelineEditorModel.DesktopCaptionItem) {
    flushCaptionDraft()
    model.pause()
    switch item {
    case .speech(let line):
      model.selectedCaption = line.key
    case .script(let idx, _):
      model.selectedText = idx
    }
    model.scrub(to: item.start + 0.01)
    syncCaptionDraft(to: item)
    DispatchQueue.main.async { captionLineFocused = true }
  }

  @ViewBuilder private func desktopCaptionTextTab(line: TimelineCaption, keys: [String]) -> some View {
    let styleID = line.style ?? ""
    let colors = model.captionColors(styleID)
    let controls = model.captionControls(styleID)
    let settings = model.captionSettings(styleID)
    let parts: [(name: String, color: String?, width: String?)] = CaptionStylePanel.parts.filter { p in
      p.name != "Format" && (
        (p.name == "Highlight" && controls.contains("highlightMode"))
          || colors.contains { $0.key == p.color }
          || (p.width.map(controls.contains) ?? false)
          || (p.name == "Stroke" && controls.contains("strokeWidth"))
          || (p.name == "Background" && controls.contains("backgroundBox"))
          || (p.name == "Shadow" && controls.contains("shadowParams"))
      )
    } + (controls.contains("glow") ? [("Glow", nil, nil)] : [])
      + ((controls.contains("textFill") || controls.contains("textEffects")) ? [("Effects", nil, nil)] : [])
    let activePart = parts.first { $0.name == captionStylePart } ?? parts.first
    let wScale = max(0.01, model.frameSize.width / 1080.0)
    let shownSize = (line.size ?? 52 * wScale) / wScale
    let currentFont = (line.appearance["fontFamily"] as? String) ?? "Default"
    let app = line.appearance
    let appNum: (String) -> Double? = { k in
      if let d = app[k] as? NSNumber, CFGetTypeID(d) != CFBooleanGetTypeID() { return d.doubleValue }
      if let d = settings[k] as? NSNumber, CFGetTypeID(d) != CFBooleanGetTypeID() { return d.doubleValue }
      return nil
    }
    let appBool: (String, Bool) -> Bool = { k, fallback in
      if let b = app[k] as? Bool { return b }
      if let b = settings[k] as? Bool { return b }
      return fallback
    }

    VStack(spacing: 0) {
      desktopApplyToAllCaptionsBanner()

      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          inspectorSection("Caption Text") {
            TextField("Caption", text: $captionTextDraft, axis: .vertical)
              .textFieldStyle(.plain)
              .font(.system(size: 12.5))
              .foregroundStyle(MacTheme.textPrimary)
              .tint(MacTheme.accent)
              .lineLimit(2...4)
              .padding(8)
              .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 5))
              .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(captionLineFocused ? MacTheme.accent : Color.white.opacity(0.08), lineWidth: 1))
              .focused($captionLineFocused)
              .onAppear {
                syncCaptionDraft(to: .speech(line))
                if desktop.pendingFocusTextInput {
                  desktop.pendingFocusTextInput = false
                  DispatchQueue.main.async { captionLineFocused = true }
                }
              }
              .onChange(of: line.key) { _, _ in syncCaptionDraft(to: .speech(line)) }
              .onChange(of: line.text) { _, txt in
                if !captionLineFocused {
                  captionDraftItem = .speech(line)
                  if captionTextDraft != txt { captionTextDraft = txt }
                }
              }
              .onChange(of: desktop.focusTextInputCounter) { _, _ in
                desktop.pendingFocusTextInput = false
                syncCaptionDraft(to: .speech(line))
                DispatchQueue.main.async { captionLineFocused = true }
              }
              .onSubmit { flushCaptionDraft() }
              .onChange(of: captionLineFocused) { _, foc in
                if !foc { flushCaptionDraft() }
              }
              .onDisappear { flushCaptionDraft() }
          }

          inspectorSection("Font & Size") {
            let curCustomFile = app["customFontFile"] as? String
            let curItalic = (app["italic"] as? Bool) ?? false
            let curWeight = (app["fontWeight"] as? NSNumber)?.intValue ?? 700
            let activeFontOpt = curCustomFile == nil ? model.captionFonts.first { $0.family == currentFont } : nil
            let availWeights = activeFontOpt.map { curItalic ? $0.italics : $0.weights } ?? []
            let mineFonts = MyFonts.shared.fonts
            let shownFontName = curCustomFile != nil
              ? (mineFonts.first { "mine/\($0.file)" == curCustomFile }?.title ?? currentFont)
              : currentFont
            if !model.captionFonts.isEmpty || !mineFonts.isEmpty {
              HStack {
                Text("Font").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 76, alignment: .leading)
                Button { showCaptionFontBrowser = true } label: {
                  dropdownLabel(shownFontName)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showCaptionFontBrowser) {
                  MacCaptionFontBrowser(
                    builtInFonts: model.captionFonts,
                    myFonts: mineFonts,
                    currentFamily: currentFont,
                    currentCustomFile: curCustomFile,
                    onPickMyFont: { f in
                      model.lookCaptions(keys, change: ["fontFamily": f.name, "customFontFile": "mine/\(f.file)", "fontWeight": 700, "italic": false], all: desktop.captionApplyAll)
                    },
                    onPickBuiltIn: { f in
                      model.lookCaptions(keys, change: ["fontFamily": f.family, "customFontFile": NSNull(), "fontWeight": f.weight, "italic": f.weights.isEmpty], all: desktop.captionApplyAll)
                    },
                    onImportFont: {
                      showCaptionFontBrowser = false
                      addingCaptionFont = true
                    },
                    onClose: { showCaptionFontBrowser = false }
                  )
                }
              }
            }
            if let opt = activeFontOpt, availWeights.count > 1 || (!opt.italics.isEmpty && !opt.weights.isEmpty) {
              HStack(spacing: 5) {
                Text("Style").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 76, alignment: .leading)
                if availWeights.count > 1 {
                  Menu {
                    ForEach(availWeights, id: \.self) { w in
                      Button {
                        model.lookCaptions(keys, change: ["fontFamily": opt.family, "customFontFile": NSNull(), "fontWeight": w, "italic": curItalic], all: desktop.captionApplyAll)
                      } label: {
                        if curWeight == w { Label(CaptionEditor.weightName(w), systemImage: "checkmark") } else { Text(CaptionEditor.weightName(w)) }
                      }
                    }
                  } label: { dropdownLabel(CaptionEditor.weightName(curWeight)) }
                  .menuStyle(.button).buttonStyle(.plain)
                }
                if !opt.italics.isEmpty && !opt.weights.isEmpty {
                  optionPill("Italic", active: curItalic) {
                    let nextIt = !curItalic
                    let choices = nextIt ? opt.italics : opt.weights
                    let nextW = choices.contains(curWeight) ? curWeight : (choices.min { abs($0 - curWeight) < abs($1 - curWeight) } ?? opt.weight)
                    model.lookCaptions(keys, change: ["fontFamily": opt.family, "customFontFile": NSNull(), "fontWeight": nextW, "italic": nextIt], all: desktop.captionApplyAll)
                  }
                }
              }
            }
            if controls.contains("textEffects") {
              Toggle(isOn: Binding(get: { appBool("underline", false) }, set: { v in
                model.lookCaptions(keys, change: ["underline": v], all: desktop.captionApplyAll)
              })) { Text("Underline").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary) }
              .toggleStyle(.switch).tint(MacTheme.accent)
            }

            let curVal = captionSizeDrag ?? shownSize
            inspectorSliderRow(
              "Font size",
              value: Binding(
                get: { curVal },
                set: { v in
                  captionSizeDrag = v
                  model.lookCaptions(keys, size: v, all: desktop.captionApplyAll, editing: true)
                }
              ),
              range: 16...240,
              formatted: "\(Int(curVal.rounded()))",
              // (a typed 7 is refused with a message, not set to 16, which would shrink every caption)
              rejectOutOfRange: true,
              onRejected: { model.show("Font size goes from 16 to 240", for: 1.8) },
              onCommit: {
                guard let finalVal = captionSizeDrag else { return }
                captionSizeDrag = nil
                model.lookCaptions(keys, size: finalVal, all: desktop.captionApplyAll)
              }
            )

            if controls.contains("align") {
              let curAlign = (app["align"] as? String) ?? (settings["align"] as? String) ?? "center"
              HStack(spacing: 5) {
                Text("Align").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 62, alignment: .leading)
                ForEach([("left", "Left"), ("center", "Center"), ("right", "Right")], id: \.0) { id, lbl in
                  optionPill(lbl, active: curAlign == id) {
                    model.lookCaptions(keys, change: ["align": id], all: desktop.captionApplyAll)
                  }
                }
              }
            }
            if controls.contains("case") {
              let curCase = (app["case"] as? String) ?? (settings["case"] as? String) ?? "normal"
              HStack(spacing: 5) {
                Text("Case").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 62, alignment: .leading)
                ForEach([("normal", "Aa"), ("upper", "AA"), ("lower", "aa")], id: \.0) { id, lbl in
                  optionPill(lbl, active: curCase == id) {
                    model.lookCaptions(keys, change: ["case": id], all: desktop.captionApplyAll)
                  }
                }
              }
            }
            if controls.contains("lineBreak") {
              let multi = appBool("lineBreak", true)
              HStack(spacing: 5) {
                Text("Lines").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 62, alignment: .leading)
                optionPill("Monoline", active: !multi) { model.lookCaptions(keys, change: ["lineBreak": false], all: desktop.captionApplyAll) }
                optionPill("Multiline", active: multi) { model.lookCaptions(keys, change: ["lineBreak": true], all: desktop.captionApplyAll) }
              }
            }
            if controls.contains("words") {
              let curWords = (app["words"] as? NSNumber)?.intValue ?? (settings["words"] as? NSNumber)?.intValue ?? 0
              HStack(spacing: 6) {
                Text("Words").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 62, alignment: .leading)
                Text(curWords > 0 ? "\(curWords)" : "Auto").font(.system(size: 11).monospacedDigit()).foregroundStyle(MacTheme.textPrimary).frame(width: 34, alignment: .leading)
                Stepper("", value: Binding(get: { curWords }, set: { v in
                  model.lookCaptions(keys, change: ["words": v < 1 ? NSNull() as Any : min(12, v)], all: desktop.captionApplyAll)
                }), in: 0...12).labelsHidden()
              }
            }
            if controls.contains("letterSpacing") {
              let curLS = (captionLookDrag?.key == "letterSpacing" ? captionLookDrag?.value : nil) ?? appNum("letterSpacing") ?? 0
              inspectorSliderRow("Spacing", value: Binding(get: { curLS }, set: { v in
                let r = (v * 1000).rounded() / 1000
                captionLookDrag = ("letterSpacing", r)
                model.lookCaptions(keys, change: ["letterSpacing": r], all: desktop.captionApplyAll, editing: true)
              }), range: -0.15...0.5, formatted: String(format: "%+.2f", curLS), onCommit: {
                if let d = captionLookDrag, d.key == "letterSpacing" {
                  captionLookDrag = nil
                  model.lookCaptions(keys, change: ["letterSpacing": d.value], all: desktop.captionApplyAll)
                }
              })
            }
            if controls.contains("lineHeight") {
              let curLH = (captionLookDrag?.key == "lineHeight" ? captionLookDrag?.value : nil) ?? appNum("lineHeight") ?? 1.15
              inspectorSliderRow("Line gap", value: Binding(get: { curLH }, set: { v in
                let r = (v * 100).rounded() / 100
                captionLookDrag = ("lineHeight", r)
                model.lookCaptions(keys, change: ["lineHeight": r], all: desktop.captionApplyAll, editing: true)
              }), range: 0.8...2.2, formatted: String(format: "%.2f×", curLH), onCommit: {
                if let d = captionLookDrag, d.key == "lineHeight" {
                  captionLookDrag = nil
                  model.lookCaptions(keys, change: ["lineHeight": d.value], all: desktop.captionApplyAll)
                }
              })
            }
            if controls.contains("punctuation") {
              Toggle(isOn: Binding(get: { appBool("punctuation", false) }, set: { v in
                model.lookCaptions(keys, change: ["punctuation": v], all: desktop.captionApplyAll)
              })) { Text("Punctuation").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary) }
              .toggleStyle(.switch).tint(MacTheme.accent)
            }
            if controls.contains("silences") {
              Toggle(isOn: Binding(get: { appBool("silences", false) }, set: { v in
                model.lookCaptions(keys, change: ["silences": v], all: desktop.captionApplyAll)
              })) { Text("Stay up through pauses").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary) }
              .toggleStyle(.switch).tint(MacTheme.accent)
            }
          }

          // Position, Rotation, Opacity & Keyframes
          let kfCount = model.cut.captionKeyframeTimes(line: line).count
          let capPose = model.cut.captionPlaced(line: line, at: kfCount > 0 ? model.time : line.start)
          let baseRot = desktop.captionApplyAll ? (model.cut.captionEdits.rotation ?? 0) : capPose.rotate
          let curRot = captionRotationDrag ?? baseRot
          let baseOp = desktop.captionApplyAll ? (model.cut.captionEdits.opacity ?? 1) : capPose.opacity
          let curOp = captionOpacityDrag ?? baseOp
          inspectorSection("Position & Transform") {
            if let box = line.box {
              let frameW = max(1.0, Double(model.frameSize.width))
              let frameH = max(1.0, Double(model.frameSize.height))
              let shown = MacCaptionPosition.shown(boxX: box.x, boxY: box.y, boxW: box.w, boxH: box.h, frameW: frameW, frameH: frameH)
              let curX = shown.x
              let curY = shown.y
              let moved: [String] = [line.key] + keys.filter { $0 != line.key }
              InspectorDualScrubRow(
                label: "Position",
                xValue: Binding(get: { curX }, set: { v in
                  let px = MacCaptionPosition.middle(v, y: false, frameW: frameW, frameH: frameH)
                  model.positionCaptions(moved, x: px, y: nil, all: desktop.captionApplyAll)
                }),
                yValue: Binding(get: { curY }, set: { v in
                  let px = MacCaptionPosition.middle(v, y: true, frameW: frameW, frameH: frameH)
                  model.positionCaptions(moved, x: nil, y: px, all: desktop.captionApplyAll)
                }),
                xRange: (-frameW)...frameW,
                yRange: (-frameH)...frameH,
                xFormatted: "\(Int(curX.rounded()))",
                yFormatted: "\(Int(curY.rounded()))",
                onCommit: { model.endCaptionDrag("Move") }
              )
            }
            inspectorSliderRow("Rotation", value: Binding(get: { min(180, max(-180, curRot)) }, set: { v in
              let r = v.rounded()
              captionRotationDrag = r
              model.rotateCaptions(keys, r, all: desktop.captionApplyAll, editing: true)
            }), range: -180...180, formatted: "\(Int(curRot.rounded()))°", onCommit: {
              if let r = captionRotationDrag {
                captionRotationDrag = nil
                model.rotateCaptions(keys, r, all: desktop.captionApplyAll, editing: false)
              }
            })
            inspectorSliderRow("Opacity", value: Binding(get: { curOp * 100 }, set: { v in
              let op = (v / 100 * 100).rounded() / 100
              captionOpacityDrag = op
              model.setCaptionOpacity(keys, op, all: desktop.captionApplyAll, editing: true)
            }), range: 0...100, formatted: "\(Int((curOp * 100).rounded()))%", onCommit: {
              if let op = captionOpacityDrag {
                captionOpacityDrag = nil
                model.setCaptionOpacity(keys, op, all: desktop.captionApplyAll, editing: false)
              }
            })
            PlayheadReader(model: model) { t in
              let onKf = model.cut.captionKeyframe(line: line, at: t) != nil
              let canKf = t >= line.start - 0.001 && t <= line.end + 0.001
              HStack(spacing: 8) {
                Text("Keyframes").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 62, alignment: .leading)
                Button {
                  model.toggleKeyframe()
                } label: {
                  Label(onKf ? "Remove keyframe" : "Add keyframe", systemImage: onKf ? "diamond.fill" : "diamond")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(onKf ? MacTheme.accentText : MacTheme.textPrimary)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .disabled(!canKf)
                if kfCount > 0 {
                  Text("\(kfCount)").font(.system(size: 10.5).monospacedDigit()).foregroundStyle(MacTheme.textSecondary)
                }
              }
            }
          }

          if !parts.isEmpty {
            inspectorSection("Appearance") {
              ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                  ForEach(parts, id: \.name) { p in
                    optionPill(p.name, active: p.name == activePart?.name) {
                      captionStylePart = p.name
                    }
                  }
                }
              }

              if let part = activePart {
                switch part.name {
                case "Background":
                  let styleBg = colors.first { $0.key == "backgroundColor" }?.value
                  let nowHex = (app["backgroundColor"] as? String) ?? styleBg ?? "transparent"
                  let boxOff = nowHex.trimmingCharacters(in: .whitespaces).lowercased() == "transparent" || appNum("backgroundOpacity") == 0
                  HStack(spacing: 5) {
                    Text("Background").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).lineLimit(1).frame(width: 62, alignment: .leading)
                    optionPill("None", active: boxOff) {
                      model.lookCaptions(keys, change: ["backgroundColor": "transparent", "backgroundOpacity": 0], all: desktop.captionApplyAll)
                    }
                    optionPill("On", active: !boxOff) {
                      guard boxOff else { return }
                      var patch: [String: Any] = [:]
                      if let styleBg {
                        patch = TimelineCut.captionBackgroundOn(everyCaption: desktop.captionApplyAll, styleColor: styleBg)
                        patch["backgroundOpacity"] = NSNull()
                      } else {
                        patch["backgroundColor"] = "#000000"
                        patch["backgroundOpacity"] = 0.72
                      }
                      model.lookCaptions(keys, change: patch, all: desktop.captionApplyAll)
                    }
                  }
                  if !boxOff {
                    MacColorPaletteRow(
                      label: "Color",
                      currentHex: nowHex == "transparent" ? "#000000" : nowHex,
                      eyedrop: actions.eyedrop,
                      onLivePick: { hex in model.lookCaptions(keys, change: ["backgroundColor": hex], all: desktop.captionApplyAll, editing: true) },
                      onCommitLive: { hex in model.lookCaptions(keys, change: ["backgroundColor": hex], all: desktop.captionApplyAll, editing: false) },
                      onPick: { hex in model.lookCaptions(keys, change: ["backgroundColor": hex], all: desktop.captionApplyAll) }
                    )
                    .id("\(line.key)-backgroundColor")
                    let curBgOp = (captionLookDrag?.key == "backgroundOpacity" ? captionLookDrag?.value : nil) ?? appNum("backgroundOpacity") ?? 0.72
                    inspectorSliderRow("Opacity", value: Binding(get: { curBgOp * 100 }, set: { v in
                      let r = (v / 100 * 100).rounded() / 100
                      captionLookDrag = ("backgroundOpacity", r)
                      model.lookCaptions(keys, change: ["backgroundOpacity": r], all: desktop.captionApplyAll, editing: true)
                    }), range: 0...100, formatted: "\(Int((curBgOp * 100).rounded()))%", onCommit: {
                      if let d = captionLookDrag, d.key == "backgroundOpacity" { captionLookDrag = nil; model.lookCaptions(keys, change: ["backgroundOpacity": d.value], all: desktop.captionApplyAll) }
                    })
                    let curRad = (captionLookDrag?.key == "backgroundRadius" ? captionLookDrag?.value : nil) ?? appNum("backgroundRadius") ?? 0.28
                    inspectorSliderRow("Corners", value: Binding(get: { curRad * 100 }, set: { v in
                      let r = (v / 100 * 100).rounded() / 100
                      captionLookDrag = ("backgroundRadius", r)
                      model.lookCaptions(keys, change: ["backgroundRadius": r], all: desktop.captionApplyAll, editing: true)
                    }), range: 0...100, formatted: "\(Int((curRad * 100).rounded()))", onCommit: {
                      if let d = captionLookDrag, d.key == "backgroundRadius" { captionLookDrag = nil; model.lookCaptions(keys, change: ["backgroundRadius": d.value], all: desktop.captionApplyAll) }
                    })
                    let curPX = (captionLookDrag?.key == "backgroundPadX" ? captionLookDrag?.value : nil) ?? appNum("backgroundPadX") ?? 0.34
                    inspectorSliderRow("Pad X", value: Binding(get: { curPX * 100 }, set: { v in
                      let r = (v / 100 * 100).rounded() / 100
                      captionLookDrag = ("backgroundPadX", r)
                      model.lookCaptions(keys, change: ["backgroundPadX": r], all: desktop.captionApplyAll, editing: true)
                    }), range: 0...100, formatted: "\(Int((curPX * 100).rounded()))", onCommit: {
                      if let d = captionLookDrag, d.key == "backgroundPadX" { captionLookDrag = nil; model.lookCaptions(keys, change: ["backgroundPadX": d.value], all: desktop.captionApplyAll) }
                    })
                    let curPY = (captionLookDrag?.key == "backgroundPadY" ? captionLookDrag?.value : nil) ?? appNum("backgroundPadY") ?? 0.14
                    inspectorSliderRow("Pad Y", value: Binding(get: { curPY * 100 }, set: { v in
                      let r = (v / 100 * 100).rounded() / 100
                      captionLookDrag = ("backgroundPadY", r)
                      model.lookCaptions(keys, change: ["backgroundPadY": r], all: desktop.captionApplyAll, editing: true)
                    }), range: 0...60, formatted: "\(Int((curPY * 100).rounded()))", onCommit: {
                      if let d = captionLookDrag, d.key == "backgroundPadY" { captionLookDrag = nil; model.lookCaptions(keys, change: ["backgroundPadY": d.value], all: desktop.captionApplyAll) }
                    })
                    Toggle(isOn: Binding(get: { appBool("backgroundBlur", false) }, set: { v in
                      model.lookCaptions(keys, change: ["backgroundBlur": v], all: desktop.captionApplyAll)
                    })) { Text("Frosted glass").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary) }
                    .toggleStyle(.switch).tint(MacTheme.accent)
                  }
                case "Stroke":
                  let curPreset = (app["stroke"] as? String) ?? (settings["stroke"] as? String) ?? "none"
                  let curSW = (captionLookDrag?.key == "strokeWidth" ? captionLookDrag?.value : nil)
                    ?? appNum("strokeWidth")
                    ?? (curPreset == "thin" ? 4 : curPreset == "medium" ? 8 : curPreset == "large" ? 13 : 0)
                  if controls.contains("stroke") {
                    HStack(spacing: 5) {
                      Text("Preset").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 62, alignment: .leading)
                      ForEach(["none", "thin", "medium", "large"], id: \.self) { opt in
                        optionPill(opt == "none" ? "None" : opt.capitalized, active: (appNum("strokeWidth") == 0 ? "none" : curPreset) == opt) {
                          model.lookCaptions(keys, change: ["stroke": opt, "strokeWidth": NSNull()], all: desktop.captionApplyAll)
                        }
                      }
                    }
                  }
                  if controls.contains("strokeWidth") {
                    inspectorSliderRow("Width", value: Binding(get: { curSW }, set: { v in
                      let r = (v * 10).rounded() / 10
                      captionLookDrag = ("strokeWidth", r)
                      model.lookCaptions(keys, change: ["strokeWidth": r, "stroke": NSNull()], all: desktop.captionApplyAll, editing: true)
                    }), range: 0...24, formatted: "\(Int(curSW.rounded())) px", onCommit: {
                      if let d = captionLookDrag, d.key == "strokeWidth" {
                        captionLookDrag = nil
                        model.lookCaptions(keys, change: ["strokeWidth": d.value, "stroke": NSNull()], all: desktop.captionApplyAll)
                      }
                    })
                  }
                  if curSW > 0 || (app["strokeWidth"] == nil && curPreset != "none") {
                    let outlineHex = (app["outlineColor"] as? String) ?? colors.first { $0.key == "outlineColor" }?.value ?? "#000000"
                    MacColorPaletteRow(
                      label: "Color",
                      currentHex: outlineHex,
                      eyedrop: actions.eyedrop,
                      onLivePick: { hex in model.lookCaptions(keys, change: ["outlineColor": hex], all: desktop.captionApplyAll, editing: true) },
                      onCommitLive: { hex in model.lookCaptions(keys, change: ["outlineColor": hex], all: desktop.captionApplyAll, editing: false) },
                      onPick: { hex in model.lookCaptions(keys, change: ["outlineColor": hex], all: desktop.captionApplyAll) }
                    )
                    .id("\(line.key)-outlineColor")
                  }
                case "Shadow":
                  let curSh = (app["shadow"] as? String) ?? (settings["shadow"] as? String) ?? "none"
                  let curShOp = (captionLookDrag?.key == "shadowOpacity" ? captionLookDrag?.value : nil) ?? appNum("shadowOpacity") ?? (curSh == "none" ? 0 : 0.6)
                  let shOn = curShOp > 0 || (app["shadowOpacity"] == nil && curSh != "none")
                  if controls.contains("shadow") {
                    HStack(spacing: 5) {
                      Text("Preset").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 62, alignment: .leading)
                      ForEach(["none", "small", "medium", "large"], id: \.self) { opt in
                        optionPill(opt == "none" ? "None" : opt.capitalized, active: (appNum("shadowOpacity") == 0 ? "none" : curSh) == opt) {
                          model.lookCaptions(keys, change: ["shadow": opt, "shadowOpacity": NSNull(), "shadowBlur": NSNull(), "shadowDistance": NSNull(), "shadowAngle": NSNull()], all: desktop.captionApplyAll)
                        }
                      }
                    }
                  }
                  if controls.contains("shadowParams") {
                    inspectorSliderRow("Opacity", value: Binding(get: { curShOp * 100 }, set: { v in
                      let r = (v / 100 * 100).rounded() / 100
                      captionLookDrag = ("shadowOpacity", r)
                      model.lookCaptions(keys, change: ["shadowOpacity": r], all: desktop.captionApplyAll, editing: true)
                    }), range: 0...100, formatted: "\(Int((curShOp * 100).rounded()))%", onCommit: {
                      if let d = captionLookDrag, d.key == "shadowOpacity" { captionLookDrag = nil; model.lookCaptions(keys, change: ["shadowOpacity": d.value], all: desktop.captionApplyAll) }
                    })
                  }
                  if shOn {
                    let shHex = (app["shadowColor"] as? String) ?? (settings["shadowColor"] as? String) ?? "rgba(0,0,0,0.6)"
                    MacColorPaletteRow(
                      label: "Color",
                      currentHex: shHex,
                      eyedrop: actions.eyedrop,
                      onLivePick: { hex in model.lookCaptions(keys, change: ["shadowColor": hex], all: desktop.captionApplyAll, editing: true) },
                      onCommitLive: { hex in model.lookCaptions(keys, change: ["shadowColor": hex], all: desktop.captionApplyAll, editing: false) },
                      onPick: { hex in model.lookCaptions(keys, change: ["shadowColor": hex], all: desktop.captionApplyAll) }
                    )
                    .id("\(line.key)-shadowColor")
                    if controls.contains("shadowParams") {
                      let curBlur = (captionLookDrag?.key == "shadowBlur" ? captionLookDrag?.value : nil) ?? appNum("shadowBlur") ?? 0.12
                      inspectorSliderRow("Blur", value: Binding(get: { curBlur * 100 }, set: { v in
                        let r = (v / 100 * 1000).rounded() / 1000
                        captionLookDrag = ("shadowBlur", r)
                        model.lookCaptions(keys, change: ["shadowBlur": r], all: desktop.captionApplyAll, editing: true)
                      }), range: 0...60, formatted: "\(Int((curBlur * 100).rounded()))", onCommit: {
                        if let d = captionLookDrag, d.key == "shadowBlur" { captionLookDrag = nil; model.lookCaptions(keys, change: ["shadowBlur": d.value], all: desktop.captionApplyAll) }
                      })
                      let curDist = (captionLookDrag?.key == "shadowDistance" ? captionLookDrag?.value : nil) ?? appNum("shadowDistance") ?? 0.05
                      inspectorSliderRow("Distance", value: Binding(get: { curDist * 100 }, set: { v in
                        let r = (v / 100 * 1000).rounded() / 1000
                        captionLookDrag = ("shadowDistance", r)
                        model.lookCaptions(keys, change: ["shadowDistance": r], all: desktop.captionApplyAll, editing: true)
                      }), range: 0...30, formatted: "\(Int((curDist * 100).rounded()))", onCommit: {
                        if let d = captionLookDrag, d.key == "shadowDistance" { captionLookDrag = nil; model.lookCaptions(keys, change: ["shadowDistance": d.value], all: desktop.captionApplyAll) }
                      })
                      let curAng = (captionLookDrag?.key == "shadowAngle" ? captionLookDrag?.value : nil) ?? appNum("shadowAngle") ?? 90
                      inspectorSliderRow("Angle", value: Binding(get: { curAng }, set: { v in
                        let r = v.rounded()
                        captionLookDrag = ("shadowAngle", r)
                        model.lookCaptions(keys, change: ["shadowAngle": r], all: desktop.captionApplyAll, editing: true)
                      }), range: -180...180, formatted: "\(Int(curAng.rounded()))°", onCommit: {
                        if let d = captionLookDrag, d.key == "shadowAngle" { captionLookDrag = nil; model.lookCaptions(keys, change: ["shadowAngle": d.value], all: desktop.captionApplyAll) }
                      })
                    }
                  }
                case "Highlight":
                  if controls.contains("highlightMode") {
                    let curMode = (app["highlightMode"] as? String) ?? (settings["highlightMode"] as? String) ?? "default"
                    HStack(spacing: 5) {
                      Text("Mode").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 62, alignment: .leading)
                      Menu {
                        ForEach(CaptionStylePanel.highlightModes, id: \.id) { m in
                          Button {
                            model.lookCaptions(keys, change: ["highlightMode": m.id == "default" ? NSNull() as Any : m.id], all: desktop.captionApplyAll)
                          } label: {
                            if curMode == m.id { Label(m.label, systemImage: "checkmark") } else { Text(m.label) }
                          }
                        }
                      } label: {
                        dropdownLabel(CaptionStylePanel.highlightModes.first { $0.id == curMode }?.label ?? curMode)
                      }
                      .menuStyle(.button).buttonStyle(.plain)
                    }
                  }
                  let actHex = (app["activeColor"] as? String) ?? colors.first(where: { $0.key == "activeColor" })?.value ?? "#FFD60A"
                  MacColorPaletteRow(
                    label: "Color",
                    currentHex: actHex,
                    eyedrop: actions.eyedrop,
                    onLivePick: { hex in model.lookCaptions(keys, change: ["activeColor": hex], all: desktop.captionApplyAll, editing: true) },
                    onCommitLive: { hex in model.lookCaptions(keys, change: ["activeColor": hex], all: desktop.captionApplyAll, editing: false) },
                    onPick: { hex in model.lookCaptions(keys, change: ["activeColor": hex], all: desktop.captionApplyAll) }
                  )
                  .id("\(line.key)-activeColor")
                case "Glow":
                  let curGlow = (captionLookDrag?.key == "glowBlur" ? captionLookDrag?.value : nil) ?? appNum("glowBlur") ?? 0
                  inspectorSliderRow("Intensity", value: Binding(get: { curGlow * 100 }, set: { v in
                    let r = (v / 100 * 1000).rounded() / 1000
                    captionLookDrag = ("glowBlur", r)
                    model.lookCaptions(keys, change: ["glowBlur": r], all: desktop.captionApplyAll, editing: true)
                  }), range: 0...80, formatted: curGlow > 0 ? "\(Int((curGlow * 100).rounded()))" : "Off", onCommit: {
                    if let d = captionLookDrag, d.key == "glowBlur" { captionLookDrag = nil; model.lookCaptions(keys, change: ["glowBlur": d.value], all: desktop.captionApplyAll) }
                  })
                  if curGlow > 0 {
                    let curScope = (app["glowScope"] as? String) ?? (settings["glowScope"] as? String) ?? "all"
                    HStack(spacing: 5) {
                      Text("Scope").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 62, alignment: .leading)
                      optionPill("All words", active: curScope == "all") { model.lookCaptions(keys, change: ["glowScope": "all"], all: desktop.captionApplyAll) }
                      optionPill("Active", active: curScope == "active") { model.lookCaptions(keys, change: ["glowScope": "active"], all: desktop.captionApplyAll) }
                    }
                    let glowHex = (app["glowColor"] as? String) ?? (settings["glowColor"] as? String) ?? "#FFD60A"
                    MacColorPaletteRow(
                      label: "Color",
                      currentHex: glowHex,
                      eyedrop: actions.eyedrop,
                      onLivePick: { hex in model.lookCaptions(keys, change: ["glowColor": hex], all: desktop.captionApplyAll, editing: true) },
                      onCommitLive: { hex in model.lookCaptions(keys, change: ["glowColor": hex], all: desktop.captionApplyAll, editing: false) },
                      onPick: { hex in model.lookCaptions(keys, change: ["glowColor": hex], all: desktop.captionApplyAll) }
                    )
                    .id("\(line.key)-glowColor")
                  }
                case "Effects":
                  let curGrad = (app["textGradient"] as? [String]) ?? (settings["textGradient"] as? [String]) ?? []
                  let curAng = (captionLookDrag?.key == "textGradientAngle" ? captionLookDrag?.value : nil) ?? appNum("textGradientAngle") ?? 180
                  ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                      ForEach(CaptionStylePanel.gradientPresets, id: \.id) { g in
                        let on = (g.colors.isEmpty && curGrad.isEmpty) || (!g.colors.isEmpty && curGrad == g.colors)
                        optionPill(g.name, active: on) {
                          if g.colors.isEmpty {
                            model.lookCaptions(keys, change: ["textGradient": [String](), "textGradientAngle": NSNull()], all: desktop.captionApplyAll)
                          } else {
                            model.lookCaptions(keys, change: ["textGradient": g.colors, "textGradientAngle": curAng], all: desktop.captionApplyAll)
                          }
                        }
                      }
                    }
                  }
                  if curGrad.count >= 2 {
                    MacColorPaletteRow(
                      label: "Start", currentHex: curGrad[0], eyedrop: actions.eyedrop,
                      onLivePick: { hex in var n = curGrad; n[0] = hex; model.lookCaptions(keys, change: ["textGradient": n], all: desktop.captionApplyAll, editing: true) },
                      onCommitLive: { hex in var n = curGrad; n[0] = hex; model.lookCaptions(keys, change: ["textGradient": n], all: desktop.captionApplyAll, editing: false) },
                      onPick: { hex in var n = curGrad; n[0] = hex; model.lookCaptions(keys, change: ["textGradient": n], all: desktop.captionApplyAll) }
                    )
                    .id("\(line.key)-grad0")
                    MacColorPaletteRow(
                      label: "End", currentHex: curGrad[1], eyedrop: actions.eyedrop,
                      onLivePick: { hex in var n = curGrad; n[1] = hex; model.lookCaptions(keys, change: ["textGradient": n], all: desktop.captionApplyAll, editing: true) },
                      onCommitLive: { hex in var n = curGrad; n[1] = hex; model.lookCaptions(keys, change: ["textGradient": n], all: desktop.captionApplyAll, editing: false) },
                      onPick: { hex in var n = curGrad; n[1] = hex; model.lookCaptions(keys, change: ["textGradient": n], all: desktop.captionApplyAll) }
                    )
                    .id("\(line.key)-grad1")
                    inspectorSliderRow("Angle", value: Binding(get: { curAng }, set: { v in
                      let r = v.rounded(); captionLookDrag = ("textGradientAngle", r)
                      model.lookCaptions(keys, change: ["textGradientAngle": r], all: desktop.captionApplyAll, editing: true)
                    }), range: 0...360, formatted: "\(Int(curAng.rounded()))°", onCommit: {
                      if let d = captionLookDrag, d.key == "textGradientAngle" { captionLookDrag = nil; model.lookCaptions(keys, change: ["textGradientAngle": d.value], all: desktop.captionApplyAll) }
                    })
                  }
                  Toggle(isOn: Binding(get: { appBool("hollow", false) }, set: { v in
                    model.lookCaptions(keys, change: ["hollow": v], all: desktop.captionApplyAll)
                  })) { Text("Hollow outline").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary) }
                  .toggleStyle(.switch).tint(MacTheme.accent)
                  let extOn = appBool("extrude", false)
                  Toggle(isOn: Binding(get: { extOn }, set: { v in
                    model.lookCaptions(keys, change: ["extrude": v], all: desktop.captionApplyAll)
                  })) { Text("3D depth").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary) }
                  .toggleStyle(.switch).tint(MacTheme.accent)
                  if extOn {
                    let extHex = (app["extrudeColor"] as? String) ?? (settings["extrudeColor"] as? String) ?? "#000000"
                    MacColorPaletteRow(
                      label: "Depth", currentHex: extHex, eyedrop: actions.eyedrop,
                      onLivePick: { hex in model.lookCaptions(keys, change: ["extrudeColor": hex], all: desktop.captionApplyAll, editing: true) },
                      onCommitLive: { hex in model.lookCaptions(keys, change: ["extrudeColor": hex], all: desktop.captionApplyAll, editing: false) },
                      onPick: { hex in model.lookCaptions(keys, change: ["extrudeColor": hex], all: desktop.captionApplyAll) }
                    )
                    .id("\(line.key)-extrudeColor")
                  }
                default:
                  if let key = part.color, let c = colors.first(where: { $0.key == key }) {
                    let nowHex = (app[key] as? String) ?? c.value
                    MacColorPaletteRow(
                      label: "Color",
                      currentHex: nowHex,
                      eyedrop: actions.eyedrop,
                      onLivePick: { hex in model.lookCaptions(keys, change: [key: hex], all: desktop.captionApplyAll, editing: true) },
                      onCommitLive: { hex in model.lookCaptions(keys, change: [key: hex], all: desktop.captionApplyAll, editing: false) },
                      onPick: { hex in model.lookCaptions(keys, change: [key: hex], all: desktop.captionApplyAll) }
                    )
                    .id("\(line.key)-\(key)")
                  }
                }
              }
            }
          }

          inspectorSection("Accent & Keywords") {
            let hlCount = model.cut.captionEdits.highlights?.words.count ?? 0
            HStack(spacing: 6) {
              Button { captionAccentSheet = true } label: {
                Label(hlCount > 0 ? "Word accents (\(hlCount))" : "Word accents…", systemImage: "highlighter")
                  .font(.system(size: 11, weight: .medium)).foregroundStyle(MacTheme.textPrimary)
                  .padding(.horizontal, 8).padding(.vertical, 5)
                  .background(MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
              }
              .buttonStyle(.plain)
              Button("Auto highlight") { model.autoHighlightCaptions() }
                .font(.system(size: 11)).foregroundStyle(MacTheme.accentText).buttonStyle(.plain)
              if hlCount > 0 {
                Button("Clear") { model.clearCaptionHighlights() }
                  .font(.system(size: 11)).foregroundStyle(MacTheme.textMuted).buttonStyle(.plain)
              }
            }
            if controls.contains("keywords") {
              let kwOn = appBool("keywords", false)
              Toggle(isOn: Binding(get: { kwOn }, set: { v in
                model.lookCaptions(keys, change: ["keywords": v], all: desktop.captionApplyAll)
              })) { Text("Auto keywords").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary) }
              .toggleStyle(.switch).tint(MacTheme.accent)
              if kwOn {
                let palette = CaptionEditor.keywordPalette
                let kwColors = (app["keywordColors"] as? [String]) ?? (settings["keywordColors"] as? [String]) ?? [palette[0]]
                HStack(spacing: 5) {
                  Text("Colors").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 62, alignment: .leading)
                  ForEach([1, 2, 3], id: \.self) { cnt in
                    optionPill("\(cnt)", active: kwColors.count == cnt) {
                      let next = Array((kwColors + palette.dropFirst(kwColors.count)).prefix(cnt))
                      model.lookCaptions(keys, change: ["keywordColors": next], all: desktop.captionApplyAll)
                    }
                  }
                }
                ForEach(Array(kwColors.enumerated()), id: \.offset) { idx, col in
                  MacColorPaletteRow(
                    label: ["Main", "Second", "Third"][min(idx, 2)], currentHex: col, eyedrop: actions.eyedrop,
                    onLivePick: { hex in var n = kwColors; n[idx] = hex; model.lookCaptions(keys, change: ["keywordColors": n], all: desktop.captionApplyAll, editing: true) },
                    onCommitLive: { hex in var n = kwColors; n[idx] = hex; model.lookCaptions(keys, change: ["keywordColors": n], all: desktop.captionApplyAll, editing: false) },
                    onPick: { hex in var n = kwColors; n[idx] = hex; model.lookCaptions(keys, change: ["keywordColors": n], all: desktop.captionApplyAll) }
                  )
                  .id("\(line.key)-kw\(idx)")
                }
              }
            }
            if controls.contains("emoji") {
              let emoOn = appBool("emoji", false)
              Toggle(isOn: Binding(get: { emoOn }, set: { v in
                model.lookCaptions(keys, change: ["emoji": v], all: desktop.captionApplyAll)
              })) { Text("Auto emojis").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary) }
              .toggleStyle(.switch).tint(MacTheme.accent)
              if emoOn {
                let pos = (app["emojiPosition"] as? String) ?? (settings["emojiPosition"] as? String) ?? "word"
                HStack(spacing: 5) {
                  Text("Place").font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).frame(width: 62, alignment: .leading)
                  optionPill("Word", active: pos == "word") { model.lookCaptions(keys, change: ["emojiPosition": "word"], all: desktop.captionApplyAll) }
                  optionPill("Above", active: pos == "top") { model.lookCaptions(keys, change: ["emojiPosition": "top"], all: desktop.captionApplyAll) }
                }
              }
            }
          }

          inspectorSection("Layer Order") {
            inlineLayerOrderRow()
          }
        }
      }

      HStack(spacing: 8) {
        footerButton("Duplicate", icon: "plus.square.on.square") { model.duplicateCaption() }
        Spacer()
        footerButton("Delete", icon: "trash", destructive: true) { model.deleteCaptions(keys) }
      }
      .padding(.horizontal, 12)
      .frame(height: 42)
      .background(MacTheme.headerBg)
    }
    .fileImporter(isPresented: $addingCaptionFont, allowedContentTypes: [.font, UTType(filenameExtension: "ttf") ?? .font, UTType(filenameExtension: "otf") ?? .font]) { result in
      guard case .success(let url) = result else { return }
      do {
        let f = try MyFonts.shared.add(url)
        model.lookCaptions(keys, change: ["fontFamily": f.name, "customFontFile": "mine/\(f.file)", "fontWeight": 700, "italic": false], all: desktop.captionApplyAll)
      } catch {
        captionFontError = error.localizedDescription
      }
    }
    .alert("Couldn't add the font", isPresented: Binding(get: { captionFontError != nil }, set: { if !$0 { captionFontError = nil } })) {
      Button("OK", role: .cancel) {}
    } message: { Text(captionFontError ?? "") }
    .sheet(isPresented: $captionAccentSheet) {
      CaptionHighlightPanel(model: model) { captionAccentSheet = false }
        .frame(minWidth: 420, minHeight: 480)
        .macSheet(big: true)
    }
  }

  @ViewBuilder private func desktopCaptionTemplatesTab(line: TimelineCaption, keys: [String]) -> some View {
    let styles: [CaptionStyle] = {
      var seen = Set<String>()
      return CaptionCatalog.shared.groups(for: captionFilter).flatMap(\.1).filter { seen.insert($0.id).inserted }
    }()
    VStack(spacing: 0) {
      desktopApplyToAllCaptionsBanner()

      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 5) {
          ForEach(CaptionCatalog.shared.filters, id: \.self) { f in
            Button { captionFilter = f } label: {
              Text(f)
                .font(.system(size: 10.5, weight: captionFilter == f ? .semibold : .regular))
                .foregroundStyle(captionFilter == f ? MacTheme.accentText : MacTheme.textSecondary)
                .padding(.horizontal, 8).padding(.vertical, 3.5)
                .background(captionFilter == f ? MacTheme.toggleWell : MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
      }

      ScrollView(.vertical) {
        if styles.isEmpty && captionFilter == "Favorites" {
          Text("Click the star on any caption style to save it here.")
            .font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).padding(.vertical, 28).padding(.horizontal, 16)
        } else {
          let catalog = CaptionCatalog.shared
          LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            ForEach(styles, id: \.id) { s in
              let on = line.style == s.id
              let fav = catalog.isFavorite(s.id)
              VStack(spacing: 4) {
                ZStack(alignment: .topTrailing) {
                  Button {
                    model.styleCaptions(keys, s.id, all: desktop.captionApplyAll)
                  } label: {
                    ZStack {
                      RoundedRectangle(cornerRadius: 6).fill(MacTheme.windowBg)
                      CaptionWords(style: s, scale: 0.48).padding(.horizontal, 6)
                    }
                    .frame(height: 52)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? MacTheme.accent : Color.white.opacity(0.08), lineWidth: on ? 1.75 : 1))
                  }
                  .buttonStyle(.plain)
                  Button { catalog.toggleFavorite(s.id) } label: {
                    Image(systemName: fav ? "star.fill" : "star")
                      .font(.system(size: 9.5, weight: .semibold))
                      .foregroundStyle(fav ? MacTheme.accent : Color.white.opacity(0.8))
                      .padding(4)
                      .background(Color.black.opacity(0.65), in: Circle())
                  }
                  .buttonStyle(.plain)
                  .padding(3)
                }
                Text(s.name)
                  .font(.system(size: 10, weight: on ? .semibold : .regular))
                  .foregroundStyle(on ? MacTheme.accentText : MacTheme.textSecondary)
                  .lineLimit(1)
              }
            }
          }
          .padding(.horizontal, 12)
          .padding(.bottom, 12)
        }
      }
    }
  }

  @ViewBuilder private func desktopCaptionAnimationTab(line: TimelineCaption, keys: [String]) -> some View {
    let styleID = line.style ?? ""
    let controls = model.captionControls(styleID)
    let settings = model.captionSettings(styleID)
    let extraKinds = [("Caption", "captionAnimation"), ("Each word", "wordAnimation")].filter { controls.contains($0.1) }
    let allTabs = ["In", "Out", "Loop"] + extraKinds.map(\.0)
    let activeTab = allTabs.contains(captionAnimTab) ? captionAnimTab : "In"

    VStack(spacing: 0) {
      VStack(spacing: 0) {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 14) {
            ForEach(allTabs, id: \.self) { t in
              let on = activeTab == t
              Button { captionAnimTab = t } label: {
                Text(t)
                  .font(.system(size: 11.5, weight: on ? .semibold : .regular))
                  .foregroundStyle(on ? MacTheme.accentText : MacTheme.textSecondary)
                  .padding(.vertical, 8)
                  .overlay(alignment: .bottom) {
                    if on { Rectangle().fill(MacTheme.accent).frame(height: 1.5) }
                  }
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, 14)
        }
        .background(MacTheme.panelBg)
        Rectangle().fill(MacTheme.subtleLine).frame(height: 1)
      }

      if let slot: TextAnimationsPage.Slot = activeTab == "In" ? .enter : activeTab == "Out" ? .exit : activeTab == "Loop" ? .loop : nil {
        desktopApplyToAllCaptionsBanner()
        let c = model.cut.captionEdits
        let applyAll = desktop.captionApplyAll
        let eff = applyAll ? (enter: c.enter, exit: c.exit, loop: c.loop) : c.effectiveMotion(for: line.key)
        let motion = slot == .enter ? eff.enter : slot == .exit ? eff.exit : eff.loop
        let list = slot == .enter ? CaptionAnimations.ins : slot == .exit ? CaptionAnimations.moves : CaptionAnimations.loops
        ScrollView(.vertical) {
          LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            Button { model.animateCaptions(slot, nil, keys: keys, all: applyAll, playing: line.key) } label: {
              desktopMotionCard(title: "None", active: motion == nil) {
                Image(systemName: "circle.slash").font(.system(size: 16)).foregroundStyle(MacTheme.textMuted)
              }
            }
            .buttonStyle(.plain)

            ForEach(Array(list.enumerated()), id: \.element.id) { n, k in
              let on = motion?.kind == k.id
              Button {
                let dur = motion?.dur ?? TextAnimations.defaultDuration
                model.animateCaptions(slot, slot == .loop ? .init(kind: k.id, speed: motion?.speed ?? 1) : .init(kind: k.id, dur: dur), keys: keys, all: applyAll, playing: line.key)
              } label: {
                desktopMotionCard(title: TextAnimations.name(k, out: slot == .exit), active: on) {
                  TextAnimationLoop(kind: CaptionAnimations.isTyping(k.id) ? "type" : k.id == CaptionAnimations.singleLine ? "pop" : k.id, slot: slot, phase: Double(n) * 0.11)
                }
              }
              .buttonStyle(.plain)
            }
          }
          .padding(12)
        }

        if let m = motion, !CaptionAnimations.isTyping(m.kind), m.kind != CaptionAnimations.singleLine {
          let longest = min(TextAnimations.longest, max(0.1, line.length))
          let val = slot == .loop ? (m.speed ?? 1) : min(longest, m.dur ?? TextAnimations.defaultDuration)
          VStack(spacing: 0) {
            Rectangle().fill(MacTheme.hairline).frame(height: 1)
            inspectorSliderRow(
              slot == .loop ? "Speed" : "Duration",
              value: Binding(
                get: { val },
                set: { v in
                  model.animateCaptions(slot, slot == .loop ? .init(kind: m.kind, speed: v) : .init(kind: m.kind, dur: v), keys: keys, all: applyAll, playing: line.key, editing: true)
                }
              ),
              range: slot == .loop ? 0.25...3.0 : 0.1...max(0.11, longest),
              formatted: slot == .loop ? String(format: "%.1f×", val) : String(format: "%.1fs", val),
              onCommit: {
                let nowEff = applyAll ? (enter: model.cut.captionEdits.enter, exit: model.cut.captionEdits.exit, loop: model.cut.captionEdits.loop) : model.cut.captionEdits.effectiveMotion(for: line.key)
                let cur = slot == .loop ? nowEff.loop : slot == .enter ? nowEff.enter : nowEff.exit
                model.animateCaptions(slot, cur, keys: keys, all: applyAll, playing: line.key)
              }
            )
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(MacTheme.headerBg)
          }
        }
      } else if let propKey = extraKinds.first(where: { $0.0 == activeTab })?.1 {
        desktopApplyToAllCaptionsBanner()
        let nowVal = (line.appearance[propKey] as? String) ?? (settings[propKey] as? String) ?? "none"
        ScrollView(.vertical) {
          LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            ForEach(model.captionAnimations, id: \.self) { opt in
              let active = nowVal == opt
              tileChip(opt == "none" ? "None" : opt.capitalized, icon: CaptionStylePanel.animationIcon[opt] ?? "sparkles", active: active) {
                model.lookCaptions(keys, change: [propKey: opt], all: desktop.captionApplyAll)
              }
            }
          }
          .padding(12)
        }
      }
    }
  }

  // MARK: - Sticker / Shape / Drawing Inspector (Sticker | Animation)

  private func stickerInspector(index j: Int, overlay o: TimelineCut.OverlayItem) -> some View {
    let basicTabTitle = o.shape != nil ? "Shape" : o.strokes != nil ? "Drawing" : "Sticker"
    return VStack(spacing: 0) {
      VStack(spacing: 0) {
        HStack(spacing: 16) {
          ForEach(MacStickerSubTab.allCases) { tab in
            let on = desktop.stickerSubTab == tab
            let title = tab == .basic ? basicTabTitle : tab.title
            Button { desktop.stickerSubTab = tab } label: {
              VStack(spacing: 0) {
                Spacer(minLength: 0)
                Text(title)
                  .font(.system(size: 12, weight: on ? .semibold : .regular))
                  .foregroundStyle(on ? MacTheme.accentText : MacTheme.textSecondary)
                Spacer(minLength: 0)
                Rectangle().fill(on ? MacTheme.accent : Color.clear).frame(height: 2)
              }
              .frame(height: MacTheme.headerHeight)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
          Spacer()
          Text(String(format: "%.1fs", o.length))
            .font(.system(size: 10.5).monospacedDigit())
            .foregroundStyle(MacTheme.textMuted)
        }
        .padding(.horizontal, 14)
        .frame(height: MacTheme.headerHeight)
        .background(MacTheme.headerBg)
        Rectangle().fill(MacTheme.hairline).frame(height: 1)
      }

      switch desktop.stickerSubTab {
      case .basic:
        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: 0) {
            if let shape = o.shape {
              inspectorSection("Fill Color") {
                MacColorPaletteRow(label: "Color", currentHex: shape.color ?? "#ffffff", eyedrop: actions.eyedrop) { hex in
                  model.recolorShape(hex)
                }
              }
            }

            if model.selectedOverlayIsOwnState {
              inspectorSection("Cutout") {
                HStack {
                  Toggle("Remove background", isOn: Binding(
                    get: { o.cutout == true },
                    set: { _ in Task { await model.toggleOverlayCutout() } }
                  ))
                  .font(.system(size: 11.5))
                  .foregroundStyle(MacTheme.textSecondary)
                  .tint(MacTheme.accent)
                  .disabled(model.cuttingOverlay)
                  if model.cuttingOverlay {
                    ProgressView().controlSize(.small)
                  }
                }
              }
            }

            inlineLayerTransformSection(
              layerID: TimelineEditorModel.overlayID(j),
              sizeRange: 0.05...2.5,
              sizeAsPercent: true,
              extraTransformRow: {
                HStack(spacing: 6) {
                  Text("Flip")
                    .font(.system(size: 11))
                    .foregroundStyle(MacTheme.textSecondary)
                    .frame(width: 62, alignment: .leading)
                  iconTogglePill("Flip H", icon: "arrow.left.and.right.righttriangle.left.righttriangle.right", active: o.flipX == true) {
                    model.flipOverlay()
                  }
                  iconTogglePill("Flip V", icon: "arrow.up.and.down.righttriangle.up.righttriangle.down", active: o.flipY == true) {
                    model.flipOverlayVertical()
                  }
                }
              }
            )

            inspectorSection("Blend", keyframeNav: true, reset: { model.setStickerOpacity(1, editing: false) }) {
              PlayheadReader(model: model) { _ in
                inspectorSliderRow(
                  "Opacity",
                  value: Binding(get: { model.selectedStickerOpacity }, set: { model.setStickerOpacity($0, editing: true) }),
                  range: 0...1,
                  displayScale: 100,
                  formatted: "\(Int((model.selectedStickerOpacity * 100).rounded()))%",
                  keyframeable: true,
                  onCommit: { model.setStickerOpacity(model.selectedStickerOpacity, editing: false) }
                )
              }
              inlineLayerOrderRow()
            }
          }
        }

        HStack(spacing: 8) {
          footerButton("Split", icon: "square.split.2x1") { model.splitOverlay() }
            .disabled(!model.canSplitOverlay)
          footerButton("Duplicate", icon: "plus.square.on.square") { model.duplicateOverlay() }
          Spacer()
          footerButton("Delete", icon: "trash", destructive: true) { model.deleteOverlay() }
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(MacTheme.headerBg)

      case .animation:
        desktopStickerAnimationPane(overlay: o)

      case .tracking:
        desktopStickerTrackingPane(index: j, overlay: o)
      }
    }
  }

  @ViewBuilder private func desktopStickerTrackingPane(index j: Int, overlay o: TimelineCut.OverlayItem) -> some View {
    // (Motion track is this sticker's own: chosen for it, or tracked this session with its keyframes still there)
    let token = o.token.id
    let on = desktop.motionTrack.isOn(for: token, hasKeyframes: !o.keyframes.isEmpty)
    let turnOn: () -> Void = {
      // (chosen anew: the target box starts on the sticker)
      if !on, let p = model.cut.stickerShown(j, at: model.time) {
        desktop.motionTrack.box = MacMotionTrackConfig.startingBox(x: p.x, y: p.y, size: p.size)
      }
      desktop.motionTrack.enabled = true
      desktop.motionTrack.stickerToken = token
    }
    // None, the section's tick and its reset arrow: tracking made this session comes off the sticker with it, in one
    // undo step (keyframes from before stay: Clear removes those)
    let turnOff: () -> Void = {
      guard !desktop.motionTrack.running else { return }
      if desktop.motionTrack.tracked.contains(token) {
        model.clearSelectedStickerKeyframes()
        desktop.motionTrack.tracked.remove(token)
      }
      desktop.motionTrack.enabled = false
      desktop.motionTrack.stickerToken = nil
    }
    let reset: () -> Void = {
      guard !desktop.motionTrack.running else { return }
      turnOff()
      let fresh = MacMotionTrackConfig()
      desktop.motionTrack.direction = fresh.direction
      desktop.motionTrack.followScale = fresh.followScale
      desktop.motionTrack.followDistance = fresh.followDistance
      desktop.motionTrack.box = fresh.box
    }
    let ticked = Binding<Bool>(get: { on }, set: { $0 ? turnOn() : turnOff() })
    ScrollView(.vertical) {
      VStack(alignment: .leading, spacing: 0) {
        inspectorSection("Tracking", toggle: ticked, reset: reset) {
          HStack(spacing: 8) {
            Button { turnOff() } label: {
              VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 6)
                  .fill(MacTheme.windowBg)
                  .frame(width: 58, height: 50)
                  .overlay {
                    Image(systemName: "nosign")
                      .font(.system(size: 16, weight: .medium))
                      .foregroundStyle(!on ? MacTheme.accentText : MacTheme.textSecondary)
                  }
                  .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(!on ? MacTheme.accent : Color.white.opacity(0.08), lineWidth: !on ? 1.5 : 1))
                Text("None")
                  .font(.system(size: 10, weight: !on ? .semibold : .regular))
                  .foregroundStyle(!on ? MacTheme.accentText : MacTheme.textSecondary)
              }
            }
            .buttonStyle(.plain)

            Button { turnOn() } label: {
              VStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 6)
                  .fill(MacTheme.windowBg)
                  .frame(width: 58, height: 50)
                  .overlay {
                    Image(systemName: "viewfinder")
                      .font(.system(size: 17, weight: .medium))
                      .foregroundStyle(on ? MacTheme.accentText : MacTheme.textSecondary)
                  }
                  .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? MacTheme.accent : Color.white.opacity(0.08), lineWidth: on ? 1.5 : 1))
                Text("Motion track")
                  .font(.system(size: 10, weight: on ? .semibold : .regular))
                  .foregroundStyle(on ? MacTheme.accentText : MacTheme.textSecondary)
              }
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
          }

          if on {
            VStack(alignment: .leading, spacing: 8) {
              Text("Position the yellow target box on the Player over the object to track.")
                .font(.system(size: 10))
                .foregroundStyle(MacTheme.textMuted)
                .fixedSize(horizontal: false, vertical: true)

              HStack(spacing: 6) {
                Text("Direction")
                  .font(.system(size: 11))
                  .foregroundStyle(MacTheme.textSecondary)
                  .frame(width: 58, alignment: .leading)
                ForEach(MacMotionTrackDirection.allCases) { dir in
                  optionPill(dir.rawValue, active: desktop.motionTrack.direction == dir) {
                    desktop.motionTrack.direction = dir
                  }
                }
              }

              Toggle("Scale — Follow tracking object", isOn: $desktop.motionTrack.followScale)
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.textSecondary)
                .tint(MacTheme.accent)

              Toggle("Distance — Follow tracking object", isOn: $desktop.motionTrack.followDistance)
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.textSecondary)
                .tint(MacTheme.accent)

              if desktop.motionTrack.running {
                ProgressView(value: desktop.motionTrack.progress)
                  .tint(MacTheme.accent)
              }

              HStack(spacing: 6) {
                Button {
                  guard !desktop.motionTrack.running else { return }
                  desktop.motionTrack.running = true
                  desktop.motionTrack.progress = 0
                  let cfg = desktop.motionTrack
                  Task {
                    let count = await model.trackSelectedSticker(
                      direction: cfg.direction,
                      box: cfg.box,
                      followScale: cfg.followScale,
                      followDistance: cfg.followDistance
                    ) { p in
                      desktop.motionTrack.progress = p
                    }
                    desktop.motionTrack.running = false
                    desktop.motionTrack.progress = 0
                    if count > 0 {
                      desktop.motionTrack.tracked.insert(token)
                      model.show("Motion tracked (\(count) keyframes)", for: 1.8)
                    } else {
                      model.show("Couldn't track object on this clip", for: 1.8)
                    }
                  }
                } label: {
                  HStack(spacing: 5) {
                    if desktop.motionTrack.running {
                      ProgressView().controlSize(.mini).tint(.white)
                    } else {
                      Image(systemName: "play.fill").font(.system(size: 10))
                    }
                    Text(desktop.motionTrack.running ? "Tracking…" : "Start")
                      .font(.system(size: 11.5, weight: .semibold))
                  }
                  .foregroundStyle(MacTheme.accentForeground)
                  .frame(maxWidth: .infinity).frame(height: 28)
                  .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .disabled(desktop.motionTrack.running)

                if !o.keyframes.isEmpty {
                  toolButton("Clear", icon: "trash") {
                    model.clearSelectedStickerKeyframes()
                    desktop.motionTrack.tracked.remove(token)
                  }
                }
              }
            }
            .padding(.top, 6)
          } else if !o.keyframes.isEmpty {
            // (tracking from an earlier session, or keyframes set by hand: still removable while the tile reads None)
            toolButton("Clear", icon: "trash") {
              model.clearSelectedStickerKeyframes()
            }
            .padding(.top, 6)
          }
        }
      }
    }
  }

  @ViewBuilder private func desktopStickerAnimationPane(overlay o: TimelineCut.OverlayItem) -> some View {
    let slot = desktop.stickerAnimSlot
    let panelSlot: StickerAnimationsPanel.Slot = slot == .enter ? .enter : slot == .exit ? .exit : .loop
    let key = slot == .enter ? "enter" : slot == .exit ? "exit" : "loop"
    let motion: EditDocument.TextMotion? = {
      switch slot {
      case .enter: return o.enter
      case .exit: return o.exit
      case .loop: return o.loop
      }
    }()
    let list = slot == .loop ? StickerAnimations.loops : (o.strokes != nil ? StickerAnimations.drawingMoves : []) + StickerAnimations.moves

    VStack(spacing: 0) {
      subTabStrip(items: MacAnimSlot.allCases, active: slot, title: \.title) { desktop.stickerAnimSlot = $0 }

      ScrollView(.vertical) {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
          Button { model.setStickerMotion(key, kind: nil) } label: {
            desktopMotionCard(title: "None", active: motion == nil) {
              Image(systemName: "circle.slash")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(MacTheme.textMuted)
            }
          }
          .buttonStyle(.plain)

          ForEach(Array(list.enumerated()), id: \.element.id) { n, k in
            let active = motion?.kind == k.id
            let title = slot == .loop ? k.name : StickerAnimations.name(k, out: slot == .exit)
            Button { model.setStickerMotion(key, kind: k.id) } label: {
              desktopMotionCard(title: title, active: active) {
                StarDoing(kind: k.id, slot: panelSlot, phase: Double(n) * 0.13)
              }
            }
            .buttonStyle(.plain)
          }
        }
        .padding(12)
      }

      if slot == .loop, let loop = o.loop {
        let cycle = loop.dur ?? StickerAnimations.defaultCycle
        VStack(spacing: 0) {
          Rectangle().fill(MacTheme.hairline).frame(height: 1)
          inspectorSliderRow(
            "Cycle",
            value: Binding(
              get: { cycle },
              set: { v in model.stickerMotionLive { c, idx in c.setOverlayLoopCycle(idx, v) } }
            ),
            range: StickerAnimations.fastest...StickerAnimations.slowest,
            formatted: String(format: "%.1fs", cycle),
            onCommit: { model.endStickerMotionLive("loop") }
          )
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .background(MacTheme.headerBg)
        }
      } else if slot != .loop, motion != nil {
        let played = StickerAnimations.lengths(enter: o.enter, exit: o.exit, length: o.length)
        let isOut = slot == .exit
        let otherDur = isOut ? (o.enter != nil ? played.enter : 0) : (o.exit != nil ? played.exit : 0)
        let maxDur = max(0.11, o.length - otherDur)
        let curDur = isOut ? played.exit : played.enter
        VStack(spacing: 0) {
          Rectangle().fill(MacTheme.hairline).frame(height: 1)
          inspectorSliderRow(
            "Duration",
            value: Binding(
              get: { curDur },
              set: { v in
                model.stickerMotionLive { c, idx in
                  if isOut { c.setOverlayMotionLengths(idx, enter: nil, exit: v) }
                  else { c.setOverlayMotionLengths(idx, enter: v, exit: nil) }
                }
              }
            ),
            range: 0.1...maxDur,
            formatted: String(format: "%.1fs", curDur),
            onCommit: { model.endStickerMotionLive(key) }
          )
          .padding(.horizontal, 14)
          .padding(.vertical, 10)
          .background(MacTheme.headerBg)
        }
      }
    }
  }

  private func desktopMotionCard<Face: View>(title: String, active: Bool, @ViewBuilder face: () -> Face) -> some View {
    VStack(spacing: 4) {
      ZStack {
        RoundedRectangle(cornerRadius: 6)
          .fill(MacTheme.windowBg)
        face()
          .allowsHitTesting(false)
      }
      .frame(height: 48)
      .frame(maxWidth: .infinity)
      .clipShape(RoundedRectangle(cornerRadius: 6))
      .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(active ? MacTheme.accent : Color.white.opacity(0.08), lineWidth: active ? 1.75 : 1))

      Text(title)
        .font(.system(size: 9.5, weight: active ? .semibold : .regular))
        .foregroundStyle(active ? MacTheme.accentText : MacTheme.textSecondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
  }

  /// Inline Layer Order row (To Back, Backward, Forward, To Front) inside Blend/Transform for Overlays, Text & Stickers.
  @ViewBuilder private func inlineLayerOrderRow() -> some View {
    PlayheadReader(model: model) { _ in
      let canBack = model.canArrangeLayer(front: false)
      let canStepBack = model.canArrangeLayerStep(forward: false)
      let canStepFwd = model.canArrangeLayerStep(forward: true)
      let canFront = model.canArrangeLayer(front: true)
      HStack(spacing: 5) {
        Text("Layer")
          .font(.system(size: 11))
          .foregroundStyle(MacTheme.textSecondary)
          .frame(width: 62, alignment: .leading)

        layerStepButton("arrow.down.to.line", help: "Send to Back", enabled: canBack) {
          model.arrangeSelectedLayer(front: false)
        }
        layerStepButton("arrow.down", help: "Send Backward", enabled: canStepBack) {
          model.arrangeSelectedLayerStep(forward: false)
        }
        layerStepButton("arrow.up", help: "Bring Forward", enabled: canStepFwd) {
          model.arrangeSelectedLayerStep(forward: true)
        }
        layerStepButton("arrow.up.to.line", help: "Bring to Front", enabled: canFront) {
          model.arrangeSelectedLayer(front: true)
        }
      }
    }
  }

  private func layerStepButton(_ icon: String, help: String, enabled: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon)
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(enabled ? MacTheme.textPrimary : MacTheme.textSecondary.opacity(0.42))
        .frame(maxWidth: .infinity).frame(height: 24)
        .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.white.opacity(enabled ? 0.12 : 0.05), lineWidth: 1))
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
    .help(help)
  }

  private func compactTransformIconButton(icon: String, help: String, active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon)
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(active ? MacTheme.accentText : MacTheme.textSecondary)
        .frame(width: 28, height: 24)
        .background(active ? MacTheme.toggleWell : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(active ? MacTheme.accent.opacity(0.85) : Color.white.opacity(0.08), lineWidth: 1))
    }
    .buttonStyle(.plain)
    .help(help)
  }

  private func iconTogglePill(_ title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Image(systemName: icon).font(.system(size: 10, weight: .medium))
        Text(title).font(.system(size: 10.5, weight: active ? .semibold : .medium)).lineLimit(1).fixedSize(horizontal: true, vertical: false)
      }
      .foregroundStyle(active ? MacTheme.accentText : MacTheme.textPrimary)
      .frame(maxWidth: .infinity).frame(height: 24)
      .padding(.horizontal, 6)
      .background(active ? MacTheme.toggleWell : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
      .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(active ? MacTheme.accent.opacity(0.85) : Color.white.opacity(0.08), lineWidth: 1))
    }
    .buttonStyle(.plain)
  }

  @ViewBuilder private func inlineLayerTransformSection<Extra: View>(
    layerID: String,
    sizeRange: ClosedRange<Double>?,
    sliderSizeRange: ClosedRange<Double>? = nil,
    sizeAsPercent: Bool,
    scaleReferenceSize: Double? = nil,
    @ViewBuilder extraTransformRow: @escaping () -> Extra = { EmptyView() }
  ) -> some View {
    PlayheadReader(model: model) { _ in
      if let place = model.layerPlace(layerID) {
        let W = max(1.0, Double(model.frameSize.width))
        let H = max(1.0, Double(model.frameSize.height))
        let words = model.textBlock(layerID, placeholder: TimelineTexts.placeholder).map { Graphics.textBounds($0, frameW: Int(W)) } ?? .zero
        let half = 0.5 * hypot(Double(words.width), Double(words.height)) + 0.02 * W
        let reachX = min(TimelineCut.largestZoom, max(1.0, 0.5 + max(0.25, half / max(1, W))))
        let reachY = min(TimelineCut.largestZoom, max(1.0, 0.5 + max(0.25, half / max(1, H))))
        // (the desktop's Position: two units to a project pixel, Y counting up; PositionUnits.desktopShown)
        let curX = PositionUnits.desktopShown((place.x - 0.5) * W, y: false)
        let curY = PositionUnits.desktopShown((place.y - 0.5) * H, y: true)
        let acrossX: Double = 2 * reachX * W
        let acrossY: Double = 2 * reachY * H

        inspectorSection("Transform", keyframeNav: true, reset: {
          model.desktopResetLayerTransform(layerID, referenceSize: scaleReferenceSize, sized: sizeRange != nil)
        }) {
          if let sizeRange {
            if let ref = scaleReferenceSize, ref > 0 {
              let pctRange = (sizeRange.lowerBound / ref * 100)...(sizeRange.upperBound / ref * 100)
              let pctSliderRange = sliderSizeRange.map { ($0.lowerBound / ref * 100)...($0.upperBound / ref * 100) }
              let curPct = place.size / ref * 100
              inspectorSliderRow("Scale",
                              value: Binding(get: { curPct }, set: { v in
                                if var p = model.layerPlace(layerID) { p.size = v / 100.0 * ref; model.setLayerPlace(layerID, p, part: .size, snap: true, fields: [.size]) }
                              }),
                              range: pctRange,
                              sliderRange: pctSliderRange,
                              formatted: "\(Int(curPct.rounded()))%",
                              keyframeable: true,
                              onStart: { model.beginLayerGesture() },
                              onCommit: { model.endLayerGesture("Scale") })
            } else {
              inspectorSliderRow("Scale",
                              value: Binding(get: { place.size }, set: { v in
                                if var p = model.layerPlace(layerID) { p.size = v; model.setLayerPlace(layerID, p, part: .size, snap: true, fields: [.size]) }
                              }),
                              range: sizeRange,
                              sliderRange: sliderSizeRange,
                              displayScale: sizeAsPercent ? 100 : 1,
                              formatted: sizeAsPercent ? "\(Int((place.size * 100).rounded()))%" : "\(Int(place.size.rounded()))",
                              keyframeable: true,
                              onStart: { model.beginLayerGesture() },
                              onCommit: { model.endLayerGesture("Scale") })
            }
          }

          InspectorDualScrubRow(
            label: "Position",
            xValue: Binding(get: { curX }, set: { v in
              if var p = model.layerPlace(layerID) {
                p.x = 0.5 + PositionUnits.desktopPixels(v, y: false) / W
                model.setLayerPlace(layerID, p, part: .size, snap: true, fields: [.x])
              }
            }),
            yValue: Binding(get: { curY }, set: { v in
              if var p = model.layerPlace(layerID) {
                p.y = 0.5 + PositionUnits.desktopPixels(v, y: true) / H
                model.setLayerPlace(layerID, p, part: .size, snap: true, fields: [.y])
              }
            }),
            xRange: -acrossX...acrossX,
            yRange: -acrossY...acrossY,
            xFormatted: "\(Int(curX.rounded()))",
            yFormatted: "\(Int(curY.rounded()))",
            keyframeModel: model,
            onStart: { model.beginLayerGesture() },
            onCommit: { model.endLayerGesture("Move") }
          )

          inspectorSliderRow("Rotate",
                          value: Binding(get: { place.rotate }, set: { v in
                            if var p = model.layerPlace(layerID) { p.rotate = v; model.setLayerPlace(layerID, p, part: .size, snap: true, fields: [.rotate]) }
                          }),
                          range: -180...180,
                          formatted: "\(Int(place.rotate.rounded()))°",
                          keyframeable: true,
                          onStart: { model.beginLayerGesture() },
                          onCommit: { model.endLayerGesture("Rotate") })

          canvasAlignRow { align in
            model.beginLayerGesture()
            if var p = model.layerPlace(layerID) {
              let hw: Double
              let hh: Double
              if words.width > 0 && words.height > 0 {
                hw = min(0.5, Double(words.width) / (2 * W))
                hh = min(0.5, Double(words.height) / (2 * H))
              } else {
                let aspect: Double = {
                  // (the layer's own overlay, selected singly or the lead of several)
                  if let ovIdx = TimelineEditorModel.clipOverlayIndex(layerID),
                     model.cut.clipOverlays.indices.contains(ovIdx) {
                    return model.clipOverlayShownAspect(model.clipOverlayShown(ovIdx))
                  }
                  return 1.0
                }()
                let snapped = LayerSnap.halves(size: p.size, aspect: aspect, frameWidth: W, frameHeight: H, turn: p.rotate)
                if snapped.0 > 0 || snapped.1 > 0 {
                  hw = min(0.5, snapped.0)
                  hh = min(0.5, snapped.1)
                } else {
                  hw = min(0.5, p.size / 2)
                  hh = min(0.5, (p.size * W / max(0.01, aspect)) / (2 * H))
                }
              }
              switch align {
              case .left: p.x = hw
              case .centerH: p.x = 0.5
              case .right: p.x = 1 - hw
              case .top: p.y = hh
              case .centerV: p.y = 0.5
              case .bottom: p.y = 1 - hh
              }
              let sideways = align == .left || align == .centerH || align == .right
              model.setLayerPlace(layerID, p, part: .size, snap: true, fields: sideways ? [.x] : [.y])
            }
            model.endLayerGesture("Align")
          }

          extraTransformRow()
        }
      }
    }
  }


  private var projectInspector: some View {
    let projectPath = model.store.dir.path
    return VStack(spacing: 0) {
      singleTabHeader("Details", badge: nil)

      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          VStack(alignment: .leading, spacing: 12) {
            detailRow("Name:", model.store.title)
            HStack(alignment: .top, spacing: 10) {
              Text("Path:")
                .font(.system(size: 11.5))
                .foregroundStyle(MacTheme.textMuted)
                .frame(width: 90, alignment: .leading)
              Text(projectPath)
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.textPrimary)
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(projectPath)
            }
            detailRow("Color space:", MacProjectDetails.colorSpaceText(hdrFootage: detailsHDRFootage, savesHDR: model.store.settings.savesHDR))
            detailRow("Duration:", TimelineEditor.clock(model.cut.videoLength))
            let ovTrackCount = Set(model.cut.clipOverlayRows).count
            detailRow("Tracks:", "\(model.cut.pieces.isEmpty ? 0 : 1) video · \(ovTrackCount) \(ovTrackCount == 1 ? "overlay" : "overlays") · \(Set(model.cut.trackRows).count) audio")
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 14)

          Rectangle().fill(MacTheme.subtleLine).frame(height: 1)
            .padding(.horizontal, 16)

          VStack(alignment: .leading, spacing: 12) {
            detailRow("Aspect ratio:", model.desktopRatioReadout)
            detailRow("Resolution:", model.desktopResolutionReadout)
            detailRow("Frame rate:", MacProjectDetails.frameRateText(exportFPS: model.store.settings.export(format: model.format).fps, editFPS: model.cut.fps))
            detailRow("Proxy:", desktop.previewQuality == .performance ? "540p" : "Off")
            detailRow("Free layer:", desktop.mainTrackMagnet ? "Off" : "On")
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 14)

          Rectangle().fill(MacTheme.subtleLine).frame(height: 1)
            .padding(.horizontal, 16)

          VStack(alignment: .leading, spacing: 8) {
            Text("Quick Canvas")
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(MacTheme.textMuted)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
              toolButton("Aspect Ratio", icon: "aspectratio", action: actions.openRatio)
                .accessibilityIdentifier("mac.inspector.aspectRatio")
              toolButton("Background", icon: "square.grid.2x2", action: actions.openBackground)
                .disabled(model.cut.pieces.isEmpty)
              toolButton("Edit Cover", icon: "photo.on.rectangle", action: actions.openCover)
                .disabled(model.cut.pieces.isEmpty)
              toolButton("Transcript", icon: "text.quote", action: actions.openTranscript)
                .disabled(model.cut.pieces.isEmpty)
            }
            toolButton("Back Up Project (.zip)…", icon: "externaldrive.badge.plus", action: actions.backupProject)
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 14)
        }
      }

      HStack {
        Spacer()
        Button(action: actions.openProjectSettings) {
          Text("Modify")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(MacTheme.textPrimary)
            .padding(.horizontal, 18).frame(height: 26)
            .background(MacTheme.buttonBg, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 14)
      .frame(height: 42)
      .background(MacTheme.headerBg)
    }
    .task(id: detailsFootageKey) { detailsHDRFootage = await model.showsHDRFootage() }
  }

  /// The clips Details' Color space row depends on.
  private var detailsFootageKey: String {
    let clips: [String] = model.cut.pieces.map(\.clip) + model.cut.clipOverlays.map(\.clip)
    return clips.joined(separator: "|")
  }

  private enum MacCanvasAlign: CaseIterable {
    case left, centerH, right, top, centerV, bottom

    var icon: String {
      switch self {
      case .left: return "align.horizontal.left"
      case .centerH: return "align.horizontal.center"
      case .right: return "align.horizontal.right"
      case .top: return "align.vertical.top"
      case .centerV: return "align.vertical.center"
      case .bottom: return "align.vertical.bottom"
      }
    }

    var help: String {
      switch self {
      case .left: return "Align Left"
      case .centerH: return "Align Horizontal Center"
      case .right: return "Align Right"
      case .top: return "Align Top"
      case .centerV: return "Align Vertical Center"
      case .bottom: return "Align Bottom"
      }
    }
  }

  private func canvasAlignRow(_ onAlign: @escaping (MacCanvasAlign) -> Void) -> some View {
    HStack(spacing: 6) {
      Text("Align")
        .font(.system(size: 11))
        .foregroundStyle(MacTheme.textSecondary)
        .frame(width: 62, alignment: .leading)
      HStack(spacing: 3) {
        ForEach(MacCanvasAlign.allCases, id: \.self) { align in
          Button { onAlign(align) } label: {
            Image(systemName: align.icon)
              .font(.system(size: 11, weight: .medium))
              .foregroundStyle(MacTheme.textSecondary)
              .frame(maxWidth: .infinity).frame(height: 24)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
              .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
          }
          .buttonStyle(.plain)
          .help(align.help)
        }
      }
    }
  }


  private func singleTabHeader(_ title: String, badge: String?) -> some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        VStack(spacing: 0) {
          Spacer(minLength: 0)
          Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(MacTheme.accentText)
            .lineLimit(1)
          Spacer(minLength: 0)
          Rectangle().fill(MacTheme.accent).frame(height: 2)
        }
        .fixedSize(horizontal: true, vertical: false)

        Spacer(minLength: 4)
        if let badge {
          Text(badge)
            .font(.system(size: 10.5).monospacedDigit())
            .foregroundStyle(MacTheme.textMuted)
            .fixedSize()
        }
      }
      .padding(.horizontal, 14)
      .frame(height: MacTheme.headerHeight)
      .background(MacTheme.headerBg)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)
    }
  }

  private func inspectorSection<Content: View>(
    _ title: String,
    toggle: Binding<Bool>? = nil,
    keyframeNav: Bool = false,
    reset: (() -> Void)? = nil,
    @ViewBuilder content: () -> Content
  ) -> some View {
    inspectorSection(title, toggle: toggle, keyframeNav: keyframeNav, trailingBadge: { EmptyView() }, reset: reset, content: content)
  }

  private func inspectorSection<Badge: View, Content: View>(
    _ title: String,
    toggle: Binding<Bool>? = nil,
    keyframeNav: Bool = false,
    @ViewBuilder trailingBadge: () -> Badge,
    reset: (() -> Void)? = nil,
    @ViewBuilder content: () -> Content
  ) -> some View {
    let collapsible = toggle == nil
    let isCollapsed = collapsible && collapsedSections.contains(title)
    return VStack(alignment: .leading, spacing: 9) {
      HStack(spacing: 4) {
        if let toggle {
          Button { toggle.wrappedValue.toggle() } label: {
            Image(systemName: toggle.wrappedValue ? "checkmark.square.fill" : "square")
              .font(.system(size: 12.5))
              .foregroundStyle(toggle.wrappedValue ? MacTheme.accentText : MacTheme.textMuted)
          }
          .buttonStyle(.plain)
          Text(title)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
        } else {
          Button {
            withAnimation(.easeInOut(duration: 0.14)) {
              if collapsedSections.contains(title) { collapsedSections.remove(title) }
              else { collapsedSections.insert(title) }
            }
          } label: {
            HStack(spacing: 4) {
              Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(MacTheme.textMuted)
                .frame(width: 10)
              Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(MacTheme.textPrimary)
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
        Spacer()
        trailingBadge()
        if keyframeNav && !isCollapsed {
          PlayheadReader(model: model) { _ in
            if model.keyframeButtonShows {
              let hasPrev = model.hasAdjacentKeyframe(forward: false)
              let hasNext = model.hasAdjacentKeyframe(forward: true)
              HStack(spacing: 1) {
                Button { model.jumpToKeyframe(forward: false) } label: {
                  Image(systemName: "chevron.left")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(hasPrev ? MacTheme.textSecondary : MacTheme.textMuted.opacity(0.3))
                    .frame(width: 15, height: 18)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!hasPrev)
                .help("Previous Keyframe")

                InspectorKeyframeDiamond(model: model)

                Button { model.jumpToKeyframe(forward: true) } label: {
                  Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(hasNext ? MacTheme.textSecondary : MacTheme.textMuted.opacity(0.3))
                    .frame(width: 15, height: 18)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!hasNext)
                .help("Next Keyframe")

                if model.graphButtonLit {
                  Button { model.openGraphs() } label: {
                    Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                      .font(.system(size: 9.5, weight: .semibold))
                      .foregroundStyle(MacTheme.accentText)
                      .frame(width: 18, height: 18)
                      .contentShape(Rectangle())
                  }
                  .buttonStyle(.plain)
                  .help("Keyframe Curves (⌥K)")
                }
              }
            }
          }
        }
        if let reset, !isCollapsed {
          Button(action: reset) {
            Image(systemName: "arrow.counterclockwise")
              .font(.system(size: 10.5, weight: .medium))
              .foregroundStyle(MacTheme.textMuted)
              .frame(width: 20, height: 20)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .help("Reset \(title)")
        }
      }
      if !isCollapsed {
        content()
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 11)
    .overlay(alignment: .bottom) {
      Rectangle().fill(MacTheme.subtleLine).frame(height: 1).padding(.horizontal, 14)
    }
  }

  /// Horizontal parameter row: label | slim slider | scrubbable/editable value pill | optional keyframe diamond.
  private func inspectorSliderRow(_ label: String, value: Binding<Double>, range: ClosedRange<Double>,
                               sliderRange: ClosedRange<Double>? = nil,
                               displayScale: Double = 1, formatted: String, keyframeable: Bool = false,
                               trackGradient: [Color]? = nil,
                               rejectOutOfRange: Bool = false, onRejected: (() -> Void)? = nil,
                               onStart: (() -> Void)? = nil, onCommit: @escaping () -> Void) -> some View {
    HStack(spacing: 6) {
      Text(label)
        .font(.system(size: 11))
        .foregroundStyle(MacTheme.textSecondary)
        .frame(width: 76, alignment: .leading)
        .lineLimit(1)
        .minimumScaleFactor(0.85)

      InspectorSlider(value: value, range: sliderRange ?? range, tint: MacTheme.accent, trackGradient: trackGradient) { editing in
        if editing { onStart?() } else { onCommit() }
      }

      InspectorValuePill(value: value, range: range, displayScale: displayScale, formatted: formatted, onEditingChanged: { editing in
        if editing { onStart?() } else { onCommit() }
      }, rejectOutOfRange: rejectOutOfRange, onRejected: onRejected)

      if keyframeable {
        InspectorKeyframeDiamond(model: model, row: label)
      }
    }
  }

  private func filterThumbTile(_ title: String, thumb: UIImage?, active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 4) {
        ZStack {
          if let thumb {
            Image(uiImage: thumb).resizable().scaledToFill()
          } else {
            MacTheme.windowBg
            Image(systemName: "camera.filters")
              .font(.system(size: 13, weight: .medium))
              .foregroundStyle(active ? MacTheme.accentText : MacTheme.textSecondary)
          }
        }
        .frame(height: 44)
        .frame(maxWidth: .infinity)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(active ? MacTheme.accent : Color.white.opacity(0.08), lineWidth: active ? 1.75 : 1))
        Text(title)
          .font(.system(size: 9.5, weight: active ? .semibold : .regular))
          .foregroundStyle(active ? MacTheme.accentText : MacTheme.textSecondary)
          .lineLimit(1)
      }
    }
    .buttonStyle(.plain)
  }

  private func optionPill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: 10.5, weight: active ? .semibold : .regular))
        .foregroundStyle(active ? MacTheme.accentText : MacTheme.textSecondary)
        .lineLimit(1)
        .frame(maxWidth: .infinity)
        .frame(height: 24)
        .padding(.horizontal, 6)
        .background(active ? MacTheme.toggleWell : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(active ? MacTheme.accent.opacity(0.85) : Color.clear, lineWidth: 1))
    }
    .buttonStyle(.plain)
  }

  private func tileChip(_ title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 4) {
        ZStack {
          RoundedRectangle(cornerRadius: 5)
            .fill(MacTheme.windowBg)
            .frame(height: 36)
          Image(systemName: icon)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(active ? MacTheme.accentText : MacTheme.textSecondary)
        }
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(active ? MacTheme.accent : Color.white.opacity(0.06), lineWidth: active ? 1.5 : 1))
        Text(title)
          .font(.system(size: 9.5, weight: active ? .semibold : .regular))
          .foregroundStyle(active ? MacTheme.accentText : MacTheme.textSecondary)
          .lineLimit(1)
      }
    }
    .buttonStyle(.plain)
  }

  private func dropdownLabel(_ text: String) -> some View {
    HStack {
      Text(text).font(.system(size: 11)).foregroundStyle(MacTheme.textPrimary).lineLimit(1)
      Spacer()
      Image(systemName: "chevron.down").font(.system(size: 9)).foregroundStyle(MacTheme.textMuted)
    }
    .padding(.horizontal, 8).frame(height: 24)
    .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 4))
  }

  private func toolButton(_ title: String, icon: String, accent: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 5) {
        Image(systemName: icon).font(.system(size: 11, weight: .medium))
        Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
      }
      .foregroundStyle(accent ? MacTheme.accentForeground : MacTheme.textPrimary)
      .frame(maxWidth: .infinity)
      .frame(height: 28)
      .padding(.horizontal, 8)
      .background(accent ? MacTheme.accent : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
    }
    .buttonStyle(.plain)
  }

  private func footerButton(_ title: String, icon: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 4) {
        Image(systemName: icon).font(.system(size: 10.5))
        Text(title).font(.system(size: 11, weight: .medium))
      }
      .foregroundStyle(destructive ? Color(red: 0.95, green: 0.36, blue: 0.36) : MacTheme.textPrimary)
      .padding(.horizontal, 10).frame(height: 26)
      .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
    }
    .buttonStyle(.plain)
  }

  private func detailRow(_ k: String, _ v: String) -> some View {
    HStack(alignment: .top, spacing: 8) {
      Text(k)
        .font(.system(size: 11.5))
        .foregroundStyle(MacTheme.textMuted)
        .frame(width: 88, alignment: .leading)
      Text(v)
        .font(.system(size: 11.5).monospacedDigit())
        .foregroundStyle(MacTheme.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .lineLimit(2)
    }
  }

  private func emptyHint(_ text: String) -> some View {
    Text(text)
      .font(.system(size: 11.5))
      .foregroundStyle(MacTheme.textMuted)
      .frame(maxWidth: .infinity, alignment: .center)
      .padding(.vertical, 28)
      .padding(.horizontal, 16)
  }
}

// MARK: - Desktop Text Effects, Templates, Presets & Bubbles Views

@MainActor private enum MacTextPresetTileCache {
  static var tiles: [String: UIImage] = [:]
}

struct MacTextEffectsBrowserGrid: View {
  let model: TimelineEditorModel
  var ensureTextSelected: ((((inout TimelineCut, Int) -> Void)?) -> Bool)? = nil
  var tries = false
  @MainActor private static var tiles: [String: UIImage] = [:]

  var body: some View {
    let t = model.panelText
    ScrollView(.vertical) {
      LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
        Button {
          // Never spawn a brand-new blank text clip just to clear a text effect.
          guard model.selectedText != nil else { return }
          model.styleText("Effect") { $0.takeTextLookOff($1) }
        } label: {
          effectTile(active: t != nil && t?.look == nil) {
            Image(systemName: "circle.slash")
              .font(.system(size: 17, weight: .medium))
              .foregroundStyle(MacTheme.textSecondary)
          }
        }
        .buttonStyle(.plain)

        ForEach(TextEffects.all, id: \.id) { e in
          let on = TextEffects.isOn(e.look, t)
          let trying = tries && model.isTrying("text:effect:\(e.id)")
          let add = {
            model.endLookTrial()
            let style: (inout TimelineCut, Int) -> Void = { $0.setTextEffect($1, e.look) }
            // (a new text takes the look in its own Add text step: one undo step either way)
            if model.selectedText != nil { model.styleText("Effect", style) }
            else if ensureTextSelected?(style) != true { return }
            model.playTextOnce()
          }
          Button {
            if tries { model.tryText("effect:\(e.id)") { $0.setTextEffect($1, e.look) } } else { add() }
          } label: {
            effectTile(active: on || trying) {
              if e.look.fx != nil {
                MovingEffectTile(look: e.look)
              } else if let img = picture(e.id, e.look) {
                Image(uiImage: img)
                  .resizable()
                  .scaledToFit()
                  .padding(5)
              }
            }
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("mac.text.effect.\(e.id)")
          .accessibilityValue(trying ? "Previewing" : "")
          .overlay(alignment: .bottomTrailing) { if tries { MacTextTileAdd(title: e.id, id: "mac.add.text.effect.\(e.id)", action: add) } }
          .draggable("va-text-effect:\(e.id)")
        }
      }
      .padding(.vertical, 6)
    }
  }

  private func picture(_ id: String, _ look: Cover.Look) -> UIImage? {
    if let img = Self.tiles[id] { return img }
    var layer = Cover.Layer(kind: .text, size: 0.16, text: "ART")
    layer.look = look
    guard let made = CoverPainter.text(layer, frameWidth: 300) else { return nil }
    let img = UIImage(cgImage: made.image)
    Self.tiles[id] = img
    return img
  }

  private func effectTile<Face: View>(active: Bool, @ViewBuilder face: () -> Face) -> some View {
    ZStack {
      RoundedRectangle(cornerRadius: 6)
        .fill(MacTheme.controlBg)
      face()
    }
    .frame(height: 58)
    .clipShape(RoundedRectangle(cornerRadius: 6))
    .overlay(
      RoundedRectangle(cornerRadius: 6)
        .strokeBorder(active ? MacTheme.accent : Color.white.opacity(0.08), lineWidth: active ? 1.75 : 1)
    )
  }
}

private struct MacTextTileAdd: View {
  let title: String
  let id: String
  let action: () -> Void
  var body: some View {
    let hit: CGFloat = 22, dot: CGFloat = 16
    Button(action: action) {
      Image(systemName: "plus")
        .font(.system(size: 8, weight: .bold))
        .foregroundStyle(.white)
        .frame(width: dot, height: dot)
        .background(Color.black.opacity(0.6), in: Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75))
        .frame(width: hit, height: hit, alignment: .bottomTrailing)
        .padding([.trailing, .bottom], 3)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
    .accessibilityLabel("Add \(title)")
  }
}

struct MacTextTemplatesBrowserGrid: View {
  let model: TimelineEditorModel
  var ensureTextSelected: ((((inout TimelineCut, Int) -> Void)?) -> Bool)? = nil
  var tries = false
  @State private var query = ""
  @State private var favoritesOnly = false
  @AppStorage("timelineTextTemplateFavorites") private var favoriteIDs = ""

  private var favorites: [String] {
    favoriteIDs.split(separator: "\n").map(String.init)
  }

  private func toggleFavorite(_ id: String) {
    var f = favorites
    if let i = f.firstIndex(of: id) { f.remove(at: i) } else { f.append(id) }
    favoriteIDs = f.joined(separator: "\n")
  }

  private var shown: [CoverTemplate] {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let pool = favoritesOnly ? CoverTemplate.all.filter { favorites.contains($0.id) } : CoverTemplate.all
    guard !q.isEmpty else { return pool }
    return pool.filter {
      [$0.name, $0.words ?? "", $0.id].joined(separator: " ").localizedCaseInsensitiveContains(q)
    }
  }

  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 6) {
        HStack(spacing: 5) {
          Image(systemName: "magnifyingglass")
            .font(.system(size: 11))
            .foregroundStyle(MacTheme.textMuted)
          TextField("Search templates", text: $query)
            .textFieldStyle(.plain)
            .font(.system(size: 11.5))
            .foregroundStyle(MacTheme.textPrimary)
            .tint(MacTheme.accent)
          if !query.isEmpty {
            Button { query = "" } label: {
              Image(systemName: "xmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.textMuted)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))

        Button { favoritesOnly.toggle() } label: {
          Image(systemName: favoritesOnly ? "bookmark.fill" : "bookmark")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(favoritesOnly ? MacTheme.accentText : MacTheme.textSecondary)
            .frame(width: 26, height: 26)
            .background(favoritesOnly ? MacTheme.toggleWell : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(favoritesOnly ? MacTheme.accent.opacity(0.85) : Color.clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help("Favorites")
      }
      .padding(.horizontal, 4)

      ScrollView(.vertical) {
        if shown.isEmpty {
          Text(favoritesOnly ? "Right-click a template to add it to Favorites." : "No matching templates.")
            .font(.system(size: 11))
            .foregroundStyle(MacTheme.textMuted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        } else {
          LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(shown) { t in
              let on = model.panelText != nil && (model.panelText?.template ?? "default") == t.id
              let trying = tries && model.isTrying("text:template:\(t.id)")
              let add = {
                model.endLookTrial()
                let px = t.size * model.frameSize.width
                // (a new text takes the template in its own Add text step: one undo step either way)
                if model.selectedText != nil || model.textDraft != nil { model.pickTemplate(t) }
                else if ensureTextSelected?({ c, i in c.applyTextTemplate(i, id: t.id, look: t.look, font: t.font, size: px, rotate: t.rotate) }) != true { return }
                model.playTextOnce()
              }
              Button {
                if tries {
                  let px = t.size * model.frameSize.width
                  model.tryText("template:\(t.id)") { c, i in c.applyTextTemplate(i, id: t.id, look: t.look, font: t.font, size: px, rotate: t.rotate) }
                } else {
                  add()
                }
              } label: {
                ZStack {
                  RoundedRectangle(cornerRadius: 6)
                    .fill(MacTheme.windowBg)
                  if let img = t.picture {
                    Image(uiImage: img)
                      .resizable()
                      .scaledToFit()
                      .padding(6)
                  }
                }
                .frame(height: 60)
                .overlay(
                  RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(on || trying ? MacTheme.accent : Color.white.opacity(0.08), lineWidth: trying ? 2 : (on ? 1.75 : 1))
                )
              }
              .buttonStyle(.plain)
              .accessibilityIdentifier("mac.text.template.\(t.id)")
              .accessibilityValue(trying ? "Previewing" : "")
              .overlay(alignment: .bottomTrailing) { if tries { MacTextTileAdd(title: t.name, id: "mac.add.text.template.\(t.id)", action: add) } }
              .draggable("va-text-template:\(t.id)")
              .contextMenu {
                Button(favorites.contains(t.id) ? "Remove from Favorites" : "Add to Favorites") {
                  toggleFavorite(t.id)
                }
              }
            }
          }
          .padding(.horizontal, 4)
          .padding(.bottom, 10)
        }
      }
    }
  }
}

struct MacTextPresetsInspectorPane: View {
  let model: TimelineEditorModel
  @State private var presets = TextPresets.shared
  @State private var naming = false
  @State private var renaming: TextPresets.Preset?
  @State private var name = ""
  @State private var problem: String?
  @MainActor private static var tiles: [String: UIImage] = [:]

  var body: some View {
    let list = presets.all.filter { !CaptionPresetsGrid.isCaption($0) }
    VStack(spacing: 8) {
      Button {
        name = ""
        naming = true
      } label: {
        HStack(spacing: 5) {
          Image(systemName: "plus")
            .font(.system(size: 11, weight: .semibold))
          Text("Save as Preset")
            .font(.system(size: 11.5, weight: .semibold))
        }
        .foregroundStyle(MacTheme.accentText)
        .frame(maxWidth: .infinity)
        .frame(height: 30)
        .background(MacTheme.toggleWell, in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(MacTheme.accent.opacity(0.65), lineWidth: 1))
      }
      .buttonStyle(.plain)
      .padding(.horizontal, 12)
      .padding(.top, 10)

      ScrollView(.vertical) {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
          Button {
            model.styleText("Preset") { $0.takeTextLookOff($1) }
          } label: {
            presetTile("None") {
              Image(systemName: "circle.slash")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(MacTheme.textMuted)
            }
          }
          .buttonStyle(.plain)

          ForEach(list) { p in
            Button { use(p) } label: {
              presetTile(p.name) {
                if let img = picture(p) {
                  Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .padding(4)
                }
              }
            }
            .buttonStyle(.plain)
            .contextMenu {
              Button("Rename") { name = p.name; renaming = p }
              Button("Delete", role: .destructive) { run { try await presets.delete(p) } }
            }
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)

        if list.isEmpty {
          Text("Save styled text looks here to reuse across projects.")
            .font(.system(size: 11))
            .foregroundStyle(MacTheme.textMuted)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.top, 12)
        }
      }
    }
    .task { try? await presets.refresh() }
    .alert("Name this preset", isPresented: $naming) {
      TextField("My look", text: $name)
      Button("Save") { save() }
      Button("Cancel", role: .cancel) {}
    }
    .alert("Rename preset", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
      TextField("My look", text: $name)
      Button("Save") {
        if let p = renaming {
          let n = name
          run { try await presets.rename(p, to: n) }
        }
      }
      Button("Cancel", role: .cancel) {}
    }
    .alert("Couldn't complete preset action", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(problem ?? "")
    }
  }

  private func use(_ p: TextPresets.Preset) {
    func apply() {
      model.styleText("Preset") { $0.applyTextPreset($1, p.preset) }
    }
    guard let font = p.preset["font"] as? String, !FontDownloads.hasText(font) else {
      apply()
      return
    }
    let draft = model.textDraft != nil ? model.textDraftTicket : nil
    let wasDraft = model.textDraft
    let text = model.selectedText.flatMap { model.cut.texts.indices.contains($0) ? model.cut.texts[$0] : nil }
    guard draft != nil || text != nil else { return }
    Task {
      _ = await FontDownloads.fetchText(font)
      if let draft, let wasDraft {
        model.draftPresetArrived(p.preset, ticket: draft, over: wasDraft)
        return
      }
      if let text, let j = model.selectedText, model.cut.texts.indices.contains(j), model.cut.texts[j] == text {
        apply()
      }
    }
  }

  private func save() {
    guard let preset = model.panelTextPreset else { return }
    let n = name.trimmingCharacters(in: .whitespaces).isEmpty ? "My look" : name
    run { try await presets.save(name: n, preset: preset) }
  }

  private func run(_ work: @escaping () async throws -> Void) {
    Task {
      do {
        Self.tiles.removeAll()
        try await work()
      } catch {
        problem = error.localizedDescription
      }
    }
  }

  private func picture(_ p: TextPresets.Preset) -> UIImage? {
    if let img = Self.tiles[p.id] { return img }
    let base = EditDocument.TextBlock(lines: ["Aa"], size: 48, top: 0, from: 0, to: 1)
    let probe = TimelineCut.previewBlock(base, preset: p.preset)
    guard let made = Graphics.textBlock(probe, frameW: 300) else { return nil }
    let img = UIImage(cgImage: made.image)
    Self.tiles[p.id] = img
    return img
  }

  private func presetTile<Face: View>(_ title: String, @ViewBuilder face: () -> Face) -> some View {
    VStack(spacing: 4) {
      ZStack {
        RoundedRectangle(cornerRadius: 6)
          .fill(MacTheme.windowBg)
        face()
      }
      .frame(height: 54)
      .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))

      Text(title)
        .font(.system(size: 9.5))
        .foregroundStyle(MacTheme.textSecondary)
        .lineLimit(1)
    }
  }
}

struct MacTextBubblesInspectorPane: View {
  let model: TimelineEditorModel
  @MainActor private static var tiles: [String: UIImage] = [:]

  var body: some View {
    let t = model.panelText
    VStack(spacing: 8) {
      if t?.bubble != nil {
        HStack {
          Button {
            model.styleText("Bubble") { c, i in
              if let b = c.texts[i].bubble {
                c.setTextBubble(i, b, flip: !(c.texts[i].bubbleFlip ?? false))
              }
            }
          } label: {
            HStack(spacing: 5) {
              Image(systemName: "arrow.left.and.right")
                .font(.system(size: 10.5, weight: .semibold))
              Text("Mirror Bubble")
                .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(t?.bubbleFlip == true ? MacTheme.accentText : MacTheme.textPrimary)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(t?.bubbleFlip == true ? MacTheme.toggleWell : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(t?.bubbleFlip == true ? MacTheme.accent.opacity(0.8) : Color.clear, lineWidth: 1))
          }
          .buttonStyle(.plain)
          Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
      }

      ScrollView(.vertical) {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
          Button {
            model.styleText("Bubble") { $0.setTextBubble($1, nil) }
          } label: {
            bubbleTile(title: "None", active: t?.bubble == nil) {
              Image(systemName: "circle.slash")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(MacTheme.textMuted)
            }
          }
          .buttonStyle(.plain)

          ForEach(Bubbles.designs, id: \.id) { d in
            let on = t?.bubble == d.id
            Button {
              model.styleText("Bubble") { $0.setTextBubble($1, d.id, ink: d.ink) }
              model.playTextOnce()
            } label: {
              bubbleTile(title: d.name, active: on) {
                if let img = picture(d) {
                  Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .padding(4)
                }
              }
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
      }
    }
  }

  private func picture(_ d: (id: String, name: String, ink: String)) -> UIImage? {
    if let img = Self.tiles[d.id] { return img }
    var b = EditDocument.TextBlock(lines: ["Aa"], size: 48, top: 0, from: 0, to: 1)
    b.look = Cover.Look(fill: d.ink)
    b.bubble = d.id
    guard let made = Graphics.textBlock(b, frameW: 300) else { return nil }
    let img = UIImage(cgImage: made.image)
    Self.tiles[d.id] = img
    return img
  }

  private func bubbleTile<Face: View>(title: String, active: Bool, @ViewBuilder face: () -> Face) -> some View {
    VStack(spacing: 4) {
      ZStack {
        RoundedRectangle(cornerRadius: 6)
          .fill(MacTheme.windowBg)
        face()
      }
      .frame(height: 54)
      .overlay(
        RoundedRectangle(cornerRadius: 6)
          .strokeBorder(active ? MacTheme.accent : Color.white.opacity(0.08), lineWidth: active ? 1.75 : 1)
      )

      Text(title)
        .font(.system(size: 9.5, weight: active ? .semibold : .regular))
        .foregroundStyle(active ? MacTheme.accentText : MacTheme.textSecondary)
        .lineLimit(1)
    }
  }
}

// MARK: - Inline Interactive Speed Curve Graph (Mac Right Sidebar)

struct MacInlineSpeedCurveGraph: View {
  let model: TimelineEditorModel
  let index: Int
  let isOverlay: Bool
  let curve: SpeedCurve

  @State private var dragging: (j: Int, from: SpeedCurve)?
  @State private var moved = false
  @GestureState private var gestureActive = false

  private var points: [[Double]] { curve.editable }
  private var resetTo: SpeedCurve {
    SpeedCurve.preset(curve.kind ?? SpeedCurve.custom) ?? SpeedCurve.preset(SpeedCurve.custom)!
  }

  private func activePointIndex(graphWidth: CGFloat) -> Int? {
    if let d = dragging { return d.j }
    return curve.point(near: model.curvePlayhead, within: Double(10 / max(1, graphWidth)))
  }

  var body: some View {
    PlayheadReader(model: model) { _ in
      VStack(spacing: 6) {
        GeometryReader { geo in
          let r: CGFloat = 7
          let pad: CGFloat = r + 3
          let w = max(1, geo.size.width - 2 * pad)
          let h: CGFloat = 204
          let half = max(1, h / 2 - r - 2)
          let on = activePointIndex(graphWidth: w)
          let place: (Double, Double) -> CGPoint = { x, v in
            CGPoint(x: pad + w * CGFloat(x), y: h / 2 - half * CGFloat(SpeedCurve.height(v)))
          }
          let drawn: (Double) -> CGPoint = { x in
            CGPoint(x: pad + w * CGFloat(x), y: h / 2 - half * CGFloat(curve.drawnHeight(at: x)))
          }

          VStack(spacing: 6) {
            HStack(spacing: 6) {
              Button { model.toggleCurvePlay() } label: {
                Image(systemName: model.playing ? "pause.fill" : "play.fill")
                  .font(.system(size: 10, weight: .semibold))
                  .foregroundStyle(MacTheme.textPrimary)
                  .frame(width: 24, height: 22)
                  .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
              }
              .buttonStyle(.plain)

              Text(on.map { String(format: "%.1f×", points[$0][1]) } ?? SpeedCurve.title(curve.kind))
                .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(on != nil ? MacTheme.accentText : MacTheme.textSecondary)
                .lineLimit(1)

              Spacer(minLength: 2)

              let addMode = on == nil
              let nextCurve: SpeedCurve? = addMode ? curve.adding(at: model.curvePlayhead) : on.flatMap { curve.removing($0) }
              Button {
                guard let nextCurve else { return }
                model.editCurve(nextCurve, finished: true)
              } label: {
                HStack(spacing: 3) {
                  Image(systemName: addMode ? "plus" : "minus")
                    .font(.system(size: 9, weight: .bold))
                  Text(addMode ? "Point" : "Remove")
                    .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(nextCurve == nil ? MacTheme.textMuted : MacTheme.textPrimary)
                .padding(.horizontal, 7)
                .frame(height: 22)
                .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
              }
              .buttonStyle(.plain)
              .disabled(nextCurve == nil)

              Button {
                model.editCurve(resetTo, finished: true)
              } label: {
                Image(systemName: "arrow.counterclockwise")
                  .font(.system(size: 10, weight: .medium))
                  .foregroundStyle(curve == resetTo ? MacTheme.textMuted : MacTheme.textSecondary)
                  .frame(width: 22, height: 22)
                  .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
              }
              .buttonStyle(.plain)
              .disabled(curve == resetTo)
              .help("Reset Curve")
            }

            ZStack(alignment: .topLeading) {
              RoundedRectangle(cornerRadius: 6)
                .fill(MacTheme.windowBg)

              Canvas { ctx, _ in
                var dash = Path()
                for v in [5.5, 0.55] {
                  let y = place(0, v).y
                  dash.move(to: CGPoint(x: pad, y: y))
                  dash.addLine(to: CGPoint(x: pad + w, y: y))
                }
                ctx.stroke(dash, with: .color(.white.opacity(0.12)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                var mid = Path()
                mid.move(to: CGPoint(x: pad, y: h / 2))
                mid.addLine(to: CGPoint(x: pad + w, y: h / 2))
                ctx.stroke(mid, with: .color(.white.opacity(0.22)), lineWidth: 1)

                var line = Path()
                let n = max(60, Int(w / 2))
                for k in 0...n {
                  let x = Double(k) / Double(n)
                  let pt = drawn(x)
                  if k == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
                }
                ctx.stroke(line, with: .color(MacTheme.accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

                let px = pad + w * CGFloat(model.curvePlayhead)
                var head = Path()
                head.move(to: CGPoint(x: px, y: 4))
                head.addLine(to: CGPoint(x: px, y: h - 4))
                ctx.stroke(head, with: .color(.white.opacity(0.85)), lineWidth: 1.5)

                for (j, p) in points.enumerated() {
                  let c = place(p[0], p[1])
                  let dot = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
                  ctx.fill(dot, with: .color(j == on ? MacTheme.accent : MacTheme.panelBg))
                  ctx.stroke(dot, with: .color(j == on ? .white : MacTheme.accent), lineWidth: 2)
                }
              }

              Text("10×").position(x: pad + 14, y: 10)
              Text("1×").position(x: pad + 10, y: h / 2 - 8)
              Text("0.1×").position(x: pad + 16, y: h - 10)
            }
            .frame(height: h)
            .font(.system(size: 9, weight: .medium).monospacedDigit())
            .foregroundStyle(MacTheme.textMuted)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
            .contentShape(Rectangle())
            .highPriorityGesture(
              DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .updating($gestureActive) { _, state, _ in state = true }
                .onChanged { g in
                  let x = Double((g.location.x - pad) / w)
                  if dragging == nil {
                    let hitRadius: CGFloat = 18
                    let hit = points.indices.filter { j in
                      let c = place(points[j][0], points[j][1])
                      return hypot(c.x - g.startLocation.x, c.y - g.startLocation.y) <= hitRadius
                    }.min { j, k in
                      let a = place(points[j][0], points[j][1])
                      let b = place(points[k][0], points[k][1])
                      return hypot(a.x - g.startLocation.x, a.y - g.startLocation.y) < hypot(b.x - g.startLocation.x, b.y - g.startLocation.y)
                    }
                    if let hit {
                      dragging = (hit, curve)
                      moved = false
                    } else {
                      model.scrubCurve(to: x)
                      return
                    }
                  }
                  guard let d = dragging else { return }
                  if !moved && hypot(g.translation.width, g.translation.height) < 2 { return }
                  moved = true
                  let from = d.from.editable[d.j]
                  let nx = from[0] + Double(g.translation.width / w)
                  let nh = SpeedCurve.height(from[1]) - Double(g.translation.height / half)
                  model.editCurve(d.from.moving(d.j, to: nx, speed: SpeedCurve.speed(atHeight: nh)), finished: false)
                }
                .onEnded { _ in
                  guard let d = dragging else { return }
                  dragging = nil
                  if moved { model.finishCurve() }
                  moved = false
                  let ps = curve.editable
                  if ps.indices.contains(d.j) { model.scrubCurve(to: ps[d.j][0]) }
                }
            )
            .onChange(of: gestureActive) { was, now in
              if was && !now, dragging != nil {
                dragging = nil
                if moved { model.finishCurve() }
                moved = false
              }
            }
            .onChange(of: index) { _, _ in
              if dragging != nil {
                dragging = nil
                if moved { model.finishCurve() }
                moved = false
              }
            }
            .onChange(of: isOverlay) { _, _ in
              if dragging != nil {
                dragging = nil
                if moved { model.finishCurve() }
                moved = false
              }
            }
          }
        }
        .frame(height: 240)
      }
      .onDisappear { model.finishCurve() }
    }
  }
}

/// Isolated flush-right Remove BG status badge + Cancel button so 30Hz progress ticks never re-evaluate `MacDesktopInspector.body`.
private struct MacInspectorRemoveBGStatusBadge: View {
  let dir: URL
  let clip: String
  let forStroke: Bool
  let snapping: Bool
  @State private var cutouts = CutoutJobs.shared

  var body: some View {
    if forStroke && snapping {
      Text("Applying…")
        .font(.system(size: 10.5, weight: .medium).monospacedDigit())
        .foregroundStyle(MacTheme.accentText)
        .lineLimit(1)
    } else if let st = cutouts.runningClipStatus(dir: dir, clip: clip), st.isStroke == forStroke {
      HStack(spacing: 5) {
        Text("Processing \(Int((min(1, max(0, st.progress)) * 100).rounded()))%")
          .font(.system(size: 10.5, weight: .medium).monospacedDigit())
          .foregroundStyle(MacTheme.accentText)
          .lineLimit(1)
        Button("Cancel") {
          CutoutJobs.shared.cancelActiveRemoveBG(dir: dir)
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(MacTheme.textPrimary)
        .padding(.horizontal, 6).frame(height: 18)
        .background(MacTheme.controlBg, in: Capsule())
        .buttonStyle(.plain)
        .help("Cancel background removal")
      }
    }
  }
}

/// Visual searchable Caption Font Browser popover (replaces flat native Menu).
private struct MacCaptionFontBrowser: View {
  let builtInFonts: [CaptionDeriver.Font]
  let myFonts: [MyFonts.Font]
  let currentFamily: String
  let currentCustomFile: String?
  let onPickMyFont: (MyFonts.Font) -> Void
  let onPickBuiltIn: (CaptionDeriver.Font) -> Void
  let onImportFont: () -> Void
  let onClose: () -> Void

  @State private var query = ""

  private var filteredMyFonts: [MyFonts.Font] {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !q.isEmpty else { return myFonts }
    return myFonts.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.name.localizedCaseInsensitiveContains(q) }
  }

  private var filteredBuiltIn: [CaptionDeriver.Font] {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !q.isEmpty else { return builtInFonts }
    return builtInFonts.filter { $0.family.localizedCaseInsensitiveContains(q) }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        Text("Caption Fonts")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(MacTheme.textPrimary)
        Spacer()
        Button {
          onImportFont()
        } label: {
          Label("Import…", systemImage: "plus")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(MacTheme.accentText)
        }
        .buttonStyle(.plain)
        Button("Done", action: onClose)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(MacTheme.accentText)
          .buttonStyle(.plain)
      }
      .padding(.horizontal, 14).padding(.vertical, 10)
      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 11.5))
          .foregroundStyle(MacTheme.textMuted)
        TextField("Search caption fonts…", text: $query)
          .textFieldStyle(.plain)
          .font(.system(size: 12))
          .foregroundStyle(MacTheme.textPrimary)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
        if !query.isEmpty {
          Button { query = "" } label: {
            Image(systemName: "xmark.circle.fill")
              .font(.system(size: 11.5))
              .foregroundStyle(MacTheme.textMuted)
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 10).frame(height: 30)
      .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 7))
      .padding(.horizontal, 12).padding(.vertical, 8)

      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if !filteredMyFonts.isEmpty {
            Text("My Fonts")
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(MacTheme.textMuted)
              .padding(.horizontal, 12)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
              ForEach(filteredMyFonts) { f in
                let active = currentCustomFile == "mine/\(f.file)"
                Button { onPickMyFont(f) } label: {
                  VStack(alignment: .leading, spacing: 3) {
                    Text(f.title)
                      .font(.custom(f.name, size: 15))
                      .foregroundStyle(active ? MacTheme.accentText : MacTheme.textPrimary)
                      .lineLimit(1)
                    Text("Custom")
                      .font(.system(size: 9.5))
                      .foregroundStyle(MacTheme.textMuted)
                  }
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(.horizontal, 10).padding(.vertical, 8)
                  .background(active ? MacTheme.toggleWell : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 7))
                  .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(active ? MacTheme.accent : MacTheme.subtleLine, lineWidth: active ? 1.5 : 1))
                }
                .buttonStyle(.plain)
              }
            }
            .padding(.horizontal, 12)
          }

          if !filteredBuiltIn.isEmpty {
            Text("Built-in Fonts")
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(MacTheme.textMuted)
              .padding(.horizontal, 12)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
              ForEach(filteredBuiltIn, id: \.family) { f in
                let active = currentCustomFile == nil && currentFamily == f.family
                Button { onPickBuiltIn(f) } label: {
                  VStack(alignment: .leading, spacing: 3) {
                    Text(f.family)
                      .font(.custom(f.family, size: 15))
                      .foregroundStyle(active ? MacTheme.accentText : MacTheme.textPrimary)
                      .lineLimit(1)
                    Text(f.weights.count > 1 ? "\(f.weights.count) weights" : CaptionEditor.weightName(f.weight))
                      .font(.system(size: 9.5))
                      .foregroundStyle(MacTheme.textMuted)
                  }
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .padding(.horizontal, 10).padding(.vertical, 8)
                  .background(active ? MacTheme.toggleWell : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 7))
                  .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(active ? MacTheme.accent : MacTheme.subtleLine, lineWidth: active ? 1.5 : 1))
                }
                .buttonStyle(.plain)
              }
            }
            .padding(.horizontal, 12)
          }

          if filteredMyFonts.isEmpty && filteredBuiltIn.isEmpty {
            Text("No fonts match \"\(query)\"")
              .font(.system(size: 12))
              .foregroundStyle(MacTheme.textMuted)
              .frame(maxWidth: .infinity)
              .padding(.vertical, 28)
          }
        }
        .padding(.bottom, 12)
      }
    }
    .frame(width: 390, height: 440)
    .background(MacTheme.panelBg)
  }
}

/// Isolated Custom removal instruction / snapping / stroke-tracking progress row so 30Hz progress ticks never rebuild `MacDesktopInspector.body`.
private struct MacCustomRemovalStatusRow: View {
  let dir: URL
  let clip: String?
  let snapping: Bool
  let pendingApply: Bool
  let hint: String
  @State private var cutouts = CutoutJobs.shared

  var body: some View {
    HStack(spacing: 6) {
      if snapping {
        ProgressView().controlSize(.mini).tint(MacTheme.accent)
        Text("Applying custom removal…")
          .font(.system(size: 10.5))
          .foregroundStyle(MacTheme.accentText)
      } else if let clip, let st = cutouts.runningClipStatus(dir: dir, clip: clip), st.isStroke {
        Text("Following your brush")
          .font(.system(size: 10.5))
          .foregroundStyle(MacTheme.accentText)
          .lineLimit(1)
        ProgressView(value: min(1, max(0, st.progress)))
          .tint(MacTheme.accent)
          .frame(maxWidth: 80)
      } else if pendingApply {
        Text("Selection ready — click Apply to track")
          .font(.system(size: 10.5))
          .foregroundStyle(MacTheme.accentText)
          .lineLimit(2)
      } else {
        Text(hint)
          .font(.system(size: 10))
          .foregroundStyle(MacTheme.textMuted)
          .lineLimit(2)
      }
      Spacer(minLength: 0)
    }
  }
}

