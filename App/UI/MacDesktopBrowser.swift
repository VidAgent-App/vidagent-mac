// Top-Left Media & Assets Browser for the Mac desktop editor:
// - 46pt #303030 top horizontal icon+label tab bar (Media, Audio, Text, Stickers, Effects,
//   Transitions, Captions, Filters, Adjustment) with #56BECA active tint
// - Left sub-category sidebar (104pt wide on spacious widths, separated by #070709 hairline)
// - Recessed #1C1C1C search bar + clean 2-column rounded thumbnail card grid with hover/quick + add
import SwiftUI
import AVFoundation
import PhotosUI
import UniformTypeIdentifiers
import VideoAgentCore

/// Actions wired from TimelineEditor into the desktop left browser.
struct MacBrowserActions {
  let importMedia: () -> Void
  /// The system's photo picker: what's picked comes into the project as Add media brings it in.
  let importFromPhotos: () -> Void
  let openCamera: () -> Void
  let openStockLibrary: () -> Void
  let addMediaFiles: ([URL], String?) async -> Void
  let addClipToMain: (ImportedClip, ClosedRange<Double>?) -> Void
  let addClipsToMain: ([(ImportedClip, ClosedRange<Double>?)]) -> Void
  let addClipAsOverlay: (ImportedClip, ClosedRange<Double>?) -> Void
  let addClipsAsOverlay: ([(ImportedClip, ClosedRange<Double>?)]) -> Void
  let replaceSelectedWithClip: (ImportedClip) -> Void
  var removeClips: ([ImportedClip]) -> Set<String> = { _ in [] }
  let openMusicLibrary: () -> Void
  let openSoundFX: () -> Void
  let openExtractAudio: () -> Void
  let openRecord: () -> Void
  let openTextToSpeech: () -> Void
  let addText: () -> Void
  let openAutoCaptions: () -> Void
  let openAddCaptions: () -> Void
  let openEditCaptions: () -> Void
  let importSubtitles: () -> Void
  let exportSubtitles: () -> Void
  let openTranscript: () -> Void
  let importLook: () -> Void
  let manageLooks: () -> Void
  let startDrawing: () -> Void
  /// The selected text, or a new default text at the playhead given `style` (a Text tab tile's look) in the same undo
  /// step; false when there can't be one. True with a text already selected: the look is the caller's to put on it.
  let ensureTextSelected: (((inout TimelineCut, Int) -> Void)?) -> Bool
}

struct MacDesktopBrowser: View {
  let model: TimelineEditorModel
  @Bindable var desktop: MacEditorState
  let actions: MacBrowserActions

  @State private var search = ""
  @State private var mediaSection = "Local"
  @State private var mediaFilter: MediaFilter = .all
  @State private var selectedFolder: String? = nil
  @State private var selectedMediaIDs: Set<String> = []
  @State private var lastClickedMediaID: String? = nil
  @AppStorage("timelineEffectFavorites") private var effectFavoriteIDs = ""
  @AppStorage("macBrowser.filterFavorites") private var filterFavoriteIDs = ""
  @AppStorage("macBrowser.filterRecents") private var filterRecentIDs = ""
  /// When a folder was last opened, so the second click of a double-click on it doesn't also pin the clip that
  /// appears under the pointer.
  @State private var folderOpenedAt: Date? = nil
  @State private var renamingFolder: String? = nil
  @State private var renameFolderDraft = ""
  @State private var infoClip: ImportedClip? = nil
  @State private var pendingRemoveClips: [ImportedClip] = []
  @State private var sourceTrimRanges: [String: ClosedRange<Double>] = [:]
  @State private var favorites = MacDesktopFavorites.shared
  @State private var customBgColor = Color(red: 0.14, green: 0.20, blue: 0.30)
  @State private var savedPresets = AdjustPresets.shared
  @State private var renamingPreset: AdjustPresets.Preset? = nil
  @State private var renamePresetDraft = ""
  @State private var thumbs: [String: UIImage] = [:]
  @State private var durations: [String: Double] = [:]
  @State private var dropTargeted = false
  @State private var clipDropTargetedFolders: Set<String> = []
  @State private var fileDropTargetedFolders: Set<String> = []
  @State private var allBreadcrumbDropTargeted = false
  @State private var effectCategory = "All"
  @State private var transitionTab = TransitionPanel.tabs.first?.name ?? "Basic"
  @State private var filterGroup = "All"
  @State private var audioSection = Offered.sounds ? "Sound FX" : "Tools"
  @State private var textSection = "Add Text"
  @State private var captionSection = "Auto"
  @State private var adjustmentSection = "Custom"

  enum MediaFilter: String, CaseIterable { case all = "Import", video = "Video", photo = "Photo", audio = "Audio" }

  var body: some View {
    GeometryReader { geo in
      let showSidebar = geo.size.width >= 270
      VStack(spacing: 0) {
        topTabBar
        Rectangle().fill(MacTheme.hairline).frame(height: 1)

        HStack(spacing: 0) {
          if showSidebar {
            subCategorySidebar
              .frame(width: min(108, max(86, geo.size.width * 0.28)))
            Rectangle().fill(MacTheme.hairline).frame(width: 1)
          }

          content(showInlineFilters: !showSidebar)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
      .background(MacTheme.panelBg)
      .background(LookTrialClickWatch(model: model))
    }
    .onChange(of: selectedFolder) { _, folder in
      desktop.activeMediaFolder = folder
      clipDropTargetedFolders.removeAll()
      fileDropTargetedFolders.removeAll()
      allBreadcrumbDropTargeted = false
    }
    .onChange(of: desktop.browserTab) { _, _ in model.endLookTrial() }
    .onAppear {
      desktop.activeMediaFolder = selectedFolder
    }
    // (what Edit Pilot sees as picked: the bin's order, and the trims set on them)
    .onChange(of: selectedMediaIDs) { _, ids in
      desktop.pickedMedia = model.store.clips.map(\.id).filter { ids.contains($0) }
    }
    .onChange(of: sourceTrimRanges) { _, trims in desktop.pickedMediaTrims = trims }
    .onChange(of: desktop.sourcePreviewRange) { _, next in
      if let pinned = desktop.previewingSourceClip, sourceTrimRanges[pinned.id] != next {
        sourceTrimRanges[pinned.id] = next
      }
    }
    .onChange(of: desktop.mediaBinDeleteNonce) { _, _ in
      guard desktop.browserTab == .media, !selectedMediaIDs.isEmpty else { return }
      let targets = filteredClips.filter { selectedMediaIDs.contains($0.id) }
      if !targets.isEmpty { requestRemoveClips(targets) }
    }
    .sheet(item: $infoClip) { clip in
      MacMediaClipInfoSheet(
        clip: clip,
        duration: durations[clip.id] ?? model.mediaUse.sourceLength[clip.id],
        isUsedInTimeline: usedClipIDs.contains(clip.id),
        analysis: model.store.analysis(for: clip.id),
        onRevealInFolder: { Self.openContainingFolder(for: clip.file) }
      )
      .macSheet(short: true)
    }
    .alert(
      pendingRemoveClips.count == 1 ? "Remove clip from project?" : "Remove \(pendingRemoveClips.count) clips from project?",
      isPresented: Binding(get: { !pendingRemoveClips.isEmpty }, set: { if !$0 { pendingRemoveClips = [] } })
    ) {
      Button("Cancel", role: .cancel) { pendingRemoveClips = [] }
      Button("Remove", role: .destructive) {
        let targets = pendingRemoveClips
        pendingRemoveClips = []
        executeRemoveClips(targets)
      }
    } message: {
      if pendingRemoveClips.count == 1, let only = pendingRemoveClips.first {
        if only.isLinked {
          Text("The link to \"\(only.file.lastPathComponent)\" will be removed from this project. Your original file on disk stays untouched.")
        } else {
          Text("The imported copy of \"\(only.file.lastPathComponent)\" will be deleted from this project. Any edits or rendered versions that rely on it won't be able to recover this file.")
        }
      } else if pendingRemoveClips.allSatisfy(\.isLinked) {
        Text("The links to \(pendingRemoveClips.count) external clips will be removed from this project. Your original files on disk stay untouched.")
      } else {
        Text("The imported copies of \(pendingRemoveClips.count) clips will be removed from this project (external linked files stay untouched on disk). Any edits or rendered versions that rely on them won't be able to recover deleted copies.")
      }
    }
  }

  private func isClipReferencedAnywhere(_ clipID: String) -> Bool {
    usedClipIDs.contains(clipID)
      || model.referencesClipInLiveOrHistory(clipID)
      || model.store.isClipUsedInLiveEdit(clipID)
  }

  private func requestRemoveClips(_ clips: [ImportedClip]) {
    let removable = clips.filter { !isClipReferencedAnywhere($0.id) }
    let skippedCount = clips.count - removable.count
    if removable.isEmpty {
      model.show(
        clips.count == 1
          ? "Clip is still used in the timeline or undo history"
          : "These clips are still used in the timeline or undo history",
        for: 2.2
      )
      return
    }
    if skippedCount > 0 {
      model.show("Skipped \(skippedCount) clip\(skippedCount == 1 ? "" : "s") still used in the timeline or undo history", for: 2.2)
    }
    pendingRemoveClips = removable
  }

  private func executeRemoveClips(_ clips: [ImportedClip]) {
    let removedIDs = actions.removeClips(clips)
    guard !removedIDs.isEmpty else { return }
    selectedMediaIDs.subtract(removedIDs)
    for id in removedIDs {
      sourceTrimRanges.removeValue(forKey: id)
      desktop.mediaFolders.removeValue(forKey: id)
      desktop.pickedMediaTrims.removeValue(forKey: id)
    }
    if let pinned = desktop.previewingSourceClip, removedIDs.contains(pinned.id) {
      desktop.previewingSourceClip = nil
      desktop.sourcePreviewRange = nil
      desktop.sourcePreviewSeekTime = nil
    }
    if let hov = desktop.hoverPreviewClip, removedIDs.contains(hov.id) {
      desktop.hoverPreviewClip = nil
      desktop.hoverPreviewSeekTime = nil
    }
    selectedFolder = MacMediaFolders.openFolder(selectedFolder, existing: mediaFolderNames)
  }

  private static func openContainingFolder(for fileURL: URL) {
    if let wsCls = NSClassFromString("NSWorkspace") as? NSObject.Type {
      let sharedSel = NSSelectorFromString("sharedWorkspace")
      let revealSel = NSSelectorFromString("activateFileViewerSelectingURLs:")
      if wsCls.responds(to: sharedSel),
         let ws = wsCls.perform(sharedSel)?.takeUnretainedValue() as? NSObject,
         ws.responds(to: revealSel) {
        _ = ws.perform(revealSel, with: [fileURL])
        return
      }
    }
    UIApplication.shared.open(fileURL.deletingLastPathComponent())
  }

  private func dragPayloadForClip(_ clip: ImportedClip, orderedClips: [ImportedClip]) -> String {
    func entry(_ c: ImportedClip) -> String {
      let dur = durations[c.id] ?? model.mediaUse.sourceLength[c.id]
      if let r = sourceTrimRanges[c.id], let dur, TimelineEditor.isMeaningfulSourceTrim(r, duration: dur) {
        return String(format: "%@:%.3f:%.3f", c.id, r.lowerBound, r.upperBound)
      }
      return c.id
    }
    if selectedMediaIDs.contains(clip.id) && selectedMediaIDs.count > 1 {
      let picked = orderedClips.filter { selectedMediaIDs.contains($0.id) }
      if picked.count > 1 {
        return "va-clips:" + picked.map(entry).joined(separator: "\n")
      }
    }
    return "va-clip:" + entry(clip)
  }

  // MARK: - Top Horizontal Icon + Label Tab Strip

  private var topTabBar: some View {
    ScrollViewReader { proxy in
      HStack(spacing: 0) {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 2) {
            ForEach(MacBrowserTab.offered) { tab in
              let active = desktop.browserTab == tab
              Button {
                desktop.browserTab = tab
                search = ""
              } label: {
                VStack(spacing: 3) {
                  Image(systemName: tab.icon)
                    .font(.system(size: 14, weight: active ? .semibold : .regular))
                  Text(tab.title)
                    .font(.system(size: 10, weight: active ? .semibold : .regular))
                    .lineLimit(1)
                }
                .foregroundStyle(active ? MacTheme.accentText : MacTheme.textSecondary)
                .padding(.horizontal, 8)
                .frame(minWidth: 48, maxHeight: .infinity)
                .contentShape(Rectangle())
              }
              .id(tab)
              .buttonStyle(.plain)
              .help(tab.title)
              .accessibilityIdentifier("mac.browserTab.\(tab.rawValue)")
            }
          }
          .padding(.horizontal, 6)
        }

        // Interactive right-edge overflow step button
        HStack(spacing: 0) {
          LinearGradient(colors: [.clear, MacTheme.headerBg], startPoint: .leading, endPoint: .trailing)
            .frame(width: 12, height: MacTheme.headerHeight)
            .allowsHitTesting(false)
          Button {
            let all = MacBrowserTab.offered
            if let idx = all.firstIndex(of: desktop.browserTab) {
              let next = all[(idx + 1) % all.count]
              desktop.browserTab = next
              search = ""
              withAnimation(.easeInOut(duration: 0.16)) { proxy.scrollTo(next, anchor: .center) }
            }
          } label: {
            Image(systemName: "chevron.right")
              .font(.system(size: 9.5, weight: .semibold))
              .foregroundStyle(MacTheme.textSecondary)
              .frame(width: 20, height: MacTheme.headerHeight)
              .background(MacTheme.headerBg)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .macCursor(.pointingHand)
          .help("Next Browser Tab")
        }
      }
      .onChange(of: desktop.browserTab) { _, tab in
        withAnimation(.easeInOut(duration: 0.16)) { proxy.scrollTo(tab, anchor: .center) }
      }
    }
    .frame(height: MacTheme.headerHeight)
    .background(MacTheme.headerBg)
  }

  @ViewBuilder private var subCategorySidebar: some View {
    ScrollView(.vertical, showsIndicators: false) {
      VStack(alignment: .leading, spacing: 2) {
        switch desktop.browserTab {
        case .media:
          sidebarGroupHeader("Local", expanded: true)
          ForEach(MediaFilter.allCases, id: \.self) { f in
            sidebarRow(f.rawValue, active: mediaSection == "Local" && mediaFilter == f) {
              mediaSection = "Local"
              mediaFilter = f
            }
          }
          sidebarDivider
          sidebarGroupHeader("Library", expanded: true)
          sidebarRow("Backgrounds", active: mediaSection == "Library") { mediaSection = "Library" }
          sidebarDivider
          sidebarRow("Import Files…", active: false, action: actions.importMedia)
          sidebarRow("From Photos…", active: false, action: actions.importFromPhotos)
          sidebarRow("Record Camera…", active: false, action: actions.openCamera)
          let extraMediaActions = EditorHostRuntime.shared.extraMediaSidebarActions()
          if !extraMediaActions.isEmpty {
            sidebarDivider
            ForEach(extraMediaActions) { item in
              sidebarRow(item.title, active: false) {
                item.action(model, desktop)
              }
            }
          }

        case .audio:
          sidebarGroupHeader("Audio", expanded: true)
          if Offered.sounds {
            sidebarRow("Sound FX", active: audioSection == "Sound FX") { audioSection = "Sound FX" }
            sidebarDivider
          }
          sidebarRow("Voiceover", active: false, action: actions.openRecord)
          sidebarRow("Extract audio", active: false, action: actions.openExtractAudio)
          sidebarRow("Text to speech", active: false, action: actions.openTextToSpeech)

        case .text:
          sidebarGroupHeader("Text", expanded: true)
          sidebarRow("Add text", active: textSection == "Add Text") { textSection = "Add Text" }
          if Offered.textEffects {
            sidebarRow("Text effects", active: textSection == "Effects") { textSection = "Effects" }
          }
          sidebarRow("Text templates", active: textSection == "Templates") { textSection = "Templates" }
          sidebarDivider
          sidebarRow("Auto captions", active: false) { desktop.browserTab = .captions; captionSection = "Auto" }
          sidebarRow("From script", active: false, action: actions.openAddCaptions)
          sidebarRow("Transcript", active: false, action: actions.openTranscript)

        case .effects:
          sidebarGroupHeader("Video effects", expanded: true)
          if !MacCreativeRecents.shared.effects.isEmpty {
            sidebarRow("Recents", active: effectCategory == "Recents") { effectCategory = "Recents" }
          }
          ForEach(effectCategories, id: \.self) { cat in
            sidebarRow(cat, active: effectCategory == cat) { effectCategory = cat }
          }

        case .transitions:
          sidebarGroupHeader("Transitions", expanded: true)
          sidebarRow("★ Favorites", active: transitionTab == "Favorites") { transitionTab = "Favorites" }
          if !MacCreativeRecents.shared.transitions.isEmpty {
            sidebarRow("Recents", active: transitionTab == "Recents") { transitionTab = "Recents" }
          }
          ForEach(TransitionPanel.tabs, id: \.name) { tab in
            sidebarRow(tab.name, active: transitionTab == tab.name) { transitionTab = tab.name }
          }

        case .captions:
          sidebarGroupHeader("Captions", expanded: true)
          sidebarRow("Auto captions", active: captionSection == "Auto") { captionSection = "Auto" }
          if Offered.captionStyles {
            sidebarRow("Templates", active: captionSection == "Templates") { captionSection = "Templates" }
          }
          sidebarDivider
          sidebarRow("From script", active: false, action: actions.openAddCaptions)
          if model.captionListOpens {
            sidebarRow("Edit captions", active: false, action: actions.openEditCaptions)
          }
          sidebarRow("Import .srt", active: false, action: actions.importSubtitles)
          if model.hasAnyCaptions {
            sidebarRow("Export .srt", active: false, action: actions.exportSubtitles)
          }
          sidebarRow("Transcript", active: false, action: actions.openTranscript)

        case .filters:
          sidebarGroupHeader("Filters", expanded: true)
          ForEach(filterGroups, id: \.self) { g in
            sidebarRow(g, active: filterGroup == g) { filterGroup = g }
          }
          sidebarDivider
          sidebarRow("Import .cube", active: false, action: actions.importLook)

        case .adjustment:
          sidebarGroupHeader("Adjustment", expanded: true)
          sidebarRow("Custom", active: adjustmentSection == "Custom") { adjustmentSection = "Custom" }
          sidebarRow("Presets", active: adjustmentSection == "Presets") { adjustmentSection = "Presets" }
          sidebarDivider
          sidebarRow("Import LUT", active: false, action: actions.importLook)

        case .stickers:
          sidebarGroupHeader("Stickers", expanded: true)
          sidebarRow("Shapes", active: true) {}
          sidebarDivider
          sidebarRow("Draw on canvas", active: false, action: actions.startDrawing)
        }
      }
      .padding(.horizontal, 6)
      .padding(.vertical, 8)
    }
    .background(MacTheme.panelBg)
  }

  private func sidebarGroupHeader(_ title: String, expanded: Bool) -> some View {
    HStack(spacing: 4) {
      Text(title)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(MacTheme.accentText)
        .lineLimit(1)
      Spacer(minLength: 2)
      Image(systemName: expanded ? "chevron.up" : "chevron.down")
        .font(.system(size: 8, weight: .semibold))
        .foregroundStyle(MacTheme.accentText.opacity(0.8))
    }
    .padding(.horizontal, 8).padding(.vertical, 6)
    .background(MacTheme.headerBg.opacity(0.7), in: RoundedRectangle(cornerRadius: 4))
    .padding(.bottom, 2)
  }

  private func sidebarRow(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: 11, weight: active ? .semibold : .regular))
        .foregroundStyle(active ? MacTheme.accentText : MacTheme.textSecondary)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private var sidebarDivider: some View {
    Rectangle().fill(MacTheme.subtleLine).frame(height: 1).padding(.vertical, 4).padding(.horizontal, 6)
  }

  // MARK: - Main Content Area

  @ViewBuilder private func content(showInlineFilters: Bool) -> some View {
    switch desktop.browserTab {
    case .media: mediaBin(showInlineFilters: showInlineFilters)
    case .audio: audioPane(showInlineFilters: showInlineFilters)
    case .text: textPane(showInlineFilters: showInlineFilters)
    case .stickers: stickersPane
    case .effects: effectsPane(showInlineFilters: showInlineFilters)
    case .transitions: transitionsPane(showInlineFilters: showInlineFilters)
    case .captions: captionsPane(showInlineFilters: showInlineFilters)
    case .filters: filtersPane(showInlineFilters: showInlineFilters)
    case .adjustment: adjustmentPane(showInlineFilters: showInlineFilters)
    }
  }

  // MARK: - Media Bin

  /// Whether a project clip is listed in the Media Bin: not the app's own pictures (a gap's filler, a freeze frame's
  /// still, a cover's colour-scheme backdrop, a frame the cover editor took from the video).
  static func showsInBin(_ id: String) -> Bool {
    !id.hasPrefix(TimelineCut.gapClipPrefix) && !id.hasPrefix("freeze-") && !id.hasPrefix("cover-bg-") && !id.hasPrefix("cover-frame-")
  }

  private var visibleStoreClips: [ImportedClip] {
    model.store.clips.filter { Self.showsInBin($0.id) }
  }

  private var mediaFolderNames: [String] {
    let validIDs = Set(visibleStoreClips.map(\.id))
    return MacMediaFolders.names(assigned: desktop.mediaFolders, validIDs: validIDs, empty: desktop.emptyMediaFolders)
  }

  private var usedClipIDs: Set<String> {
    // (the model's summary of what the edit uses, not the cut, so a change to the edit doesn't work the browser out again)
    var ids = model.mediaUse.clips
    for (orig, copy) in model.store.swaps where ids.contains(copy) { ids.insert(orig) }
    let trackNames = model.mediaUse.trackNames
    for c in visibleStoreClips where c.kind == .audio {
      let base = c.file.deletingPathExtension().lastPathComponent.lowercased()
      if trackNames.contains(base) || trackNames.contains(c.file.lastPathComponent.lowercased()) {
        ids.insert(c.id)
      }
    }
    return ids
  }

  private var filteredClips: [ImportedClip] {
    let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let base = visibleStoreClips.filter { c in
      if q.isEmpty {
        if let folder = selectedFolder {
          if desktop.mediaFolders[c.id] != folder { return false }
        } else {
          if desktop.mediaFolders[c.id] != nil { return false }
        }
      }
      switch mediaFilter {
      case .all: break
      case .video: if c.kind != .video { return false }
      case .photo: if c.kind != .photo { return false }
      case .audio: if c.kind != .audio { return false }
      }
      if !q.isEmpty, !c.file.lastPathComponent.lowercased().contains(q) && !c.id.lowercased().contains(q) { return false }
      return true
    }
    switch desktop.mediaSort {
    case .dateAdded:
      return base
    case .nameAsc:
      return base.sorted { $0.file.lastPathComponent.localizedStandardCompare($1.file.lastPathComponent) == .orderedAscending }
    case .nameDesc:
      return base.sorted { $0.file.lastPathComponent.localizedStandardCompare($1.file.lastPathComponent) == .orderedDescending }
    case .durationDesc:
      return base.sorted { (durations[$0.id] ?? model.mediaUse.sourceLength[$0.id] ?? 0) > (durations[$1.id] ?? model.mediaUse.sourceLength[$1.id] ?? 0) }
    case .type:
      let rank: (MediaKind) -> Int = { $0 == .video ? 0 : ($0 == .photo ? 1 : 2) }
      return base.sorted {
        let ra = rank($0.kind), rb = rank($1.kind)
        return ra != rb ? ra < rb : $0.file.lastPathComponent.localizedStandardCompare($1.file.lastPathComponent) == .orderedAscending
      }
    }
  }

  private func createFolderWithSelection(fallback clip: ImportedClip) {
    let idsToMove: [String] = selectedMediaIDs.contains(clip.id) ? Array(selectedMediaIDs) : [clip.id]
    let existing = Set(mediaFolderNames)
    var n = 1
    while existing.contains("Folder \(n)") { n += 1 }
    let folderName = "Folder \(n)"
    // (made from every clip of an open folder, that folder stays, empty, as Move to Folder leaves it)
    keepingEmptiedFolders {
      for id in idsToMove {
        desktop.mediaFolders[id] = folderName
      }
    }
    selectedMediaIDs.removeAll()
    selectedFolder = folderName
    model.show("Created “\(folderName)” (\(idsToMove.count))", for: 1.4)
  }

  /// A new folder with nothing in it, offered for naming straight away; the person then opens it and imports into it.
  private func createEmptyFolder() {
    let existing = Set(mediaFolderNames)
    var n = 1
    while existing.contains("Folder \(n)") { n += 1 }
    let folderName = "Folder \(n)"
    desktop.emptyMediaFolders.append(folderName)
    renameFolderDraft = folderName
    renamingFolder = folderName
  }

  /// Runs a change to the clips' folder tags and keeps any folder it empties, as an empty folder: taking the last
  /// clip out doesn't delete the folder (or throw the person out of it).
  private func keepingEmptiedFolders(_ change: () -> Void) {
    let before = mediaFolderNames
    change()
    let after = Set(mediaFolderNames)
    for name in before where !after.contains(name) {
      desktop.emptyMediaFolders.append(name)
    }
  }

  private func moveClipsToFolder(_ folderName: String, fallback clip: ImportedClip) {
    let idsToMove: [String] = selectedMediaIDs.contains(clip.id) ? Array(selectedMediaIDs) : [clip.id]
    keepingEmptiedFolders {
      for id in idsToMove {
        desktop.mediaFolders[id] = folderName
      }
    }
    selectedMediaIDs.removeAll()
    selectedFolder = MacMediaFolders.openFolder(selectedFolder, existing: mediaFolderNames)
    model.show("Moved \(idsToMove.count) to “\(folderName)”", for: 1.3)
  }

  private func isFolderDropTargeted(_ name: String) -> Bool {
    clipDropTargetedFolders.contains(name) || fileDropTargetedFolders.contains(name)
  }

  private func dropClips(_ payloads: [String], ontoFolder folderName: String) -> Bool {
    let validIDs = Set(visibleStoreClips.map(\.id))
    let ids = MacMediaFolders.dropClipIDs(payloads: payloads, selected: selectedMediaIDs, validIDs: validIDs)
    guard !ids.isEmpty else { return false }
    let toMove = ids.filter { desktop.mediaFolders[$0] != folderName }
    guard !toMove.isEmpty else { return true }
    keepingEmptiedFolders {
      for id in toMove {
        desktop.mediaFolders[id] = folderName
      }
    }
    if let hovered = desktop.hoverPreviewClip?.id, toMove.contains(hovered) {
      desktop.hoverPreviewClip = nil
      desktop.hoverPreviewSeekTime = nil
    }
    selectedMediaIDs.subtract(toMove)
    selectedFolder = MacMediaFolders.openFolder(selectedFolder, existing: mediaFolderNames)
    model.show("Moved \(toMove.count) to “\(folderName)”", for: 1.3)
    return true
  }

  private func dropClipsOutOfFolder(_ payloads: [String]) -> Bool {
    guard selectedFolder != nil else { return false }
    let validIDs = Set(visibleStoreClips.map(\.id))
    let ids = MacMediaFolders.dropClipIDs(payloads: payloads, selected: selectedMediaIDs, validIDs: validIDs)
    guard !ids.isEmpty else { return false }
    let toMove = ids.filter { desktop.mediaFolders[$0] != nil }
    guard !toMove.isEmpty else { return true }
    keepingEmptiedFolders {
      for id in toMove {
        desktop.mediaFolders.removeValue(forKey: id)
      }
    }
    if let hovered = desktop.hoverPreviewClip?.id, toMove.contains(hovered) {
      desktop.hoverPreviewClip = nil
      desktop.hoverPreviewSeekTime = nil
    }
    selectedMediaIDs.subtract(toMove)
    selectedFolder = MacMediaFolders.openFolder(selectedFolder, existing: mediaFolderNames)
    model.show("Moved \(toMove.count) to All", for: 1.3)
    return true
  }

  private func renameFolder(_ oldName: String, to newName: String) {
    let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed != oldName else { return }
    let nameTaken = mediaFolderNames.contains(trimmed)
    for (id, folder) in desktop.mediaFolders where folder == oldName {
      desktop.mediaFolders[id] = trimmed
    }
    if let kept = desktop.emptyMediaFolders.firstIndex(of: oldName) {
      // (renamed onto a folder that already exists: the two become one, so the old entry just goes)
      if nameTaken { desktop.emptyMediaFolders.remove(at: kept) } else { desktop.emptyMediaFolders[kept] = trimmed }
    }
    if selectedFolder == oldName { selectedFolder = trimmed }
    model.show("Renamed folder to “\(trimmed)”", for: 1.3)
  }

  private func deleteFolder(_ folderName: String) {
    for (id, folder) in desktop.mediaFolders where folder == folderName {
      desktop.mediaFolders.removeValue(forKey: id)
    }
    desktop.emptyMediaFolders.removeAll { $0 == folderName }
    if selectedFolder == folderName { selectedFolder = nil }
    model.show("Removed folder “\(folderName)” (clips moved to All)", for: 1.4)
  }

  private func handleClipTap(_ clip: ImportedClip, orderedClips: [ImportedClip], fraction: CGFloat? = nil) {
    model.endLookTrial()                               // (the player previews this clip now, not a look)
    if MacModifiers.shiftDown, let anchorID = lastClickedMediaID,
       let aIdx = orderedClips.firstIndex(where: { $0.id == anchorID }),
       let bIdx = orderedClips.firstIndex(where: { $0.id == clip.id }) {
      let lo = min(aIdx, bIdx), hi = max(aIdx, bIdx)
      for idx in lo...hi { selectedMediaIDs.insert(orderedClips[idx].id) }
      return
    }
    if MacModifiers.commandDown {
      selectedMediaIDs = MacMediaSelection.commandClick(
        current: selectedMediaIDs,
        clicked: clip.id,
        pinnedID: desktop.previewingSourceClip?.id,
        visibleIDs: orderedClips.map(\.id)
      )
      lastClickedMediaID = clip.id
      return
    }
    if let opened = folderOpenedAt, Date().timeIntervalSince(opened) < 0.35 { return }
    selectedMediaIDs.removeAll()
    lastClickedMediaID = clip.id
    model.pause()
    desktop.hoverPreviewClip = nil
    desktop.hoverPreviewSeekTime = nil
    let dur: Double? = durations[clip.id] ?? model.mediaUse.sourceLength[clip.id]
    let tap = MacMediaBinTap.plain(
      clipID: clip.id,
      isPhoto: clip.kind == .photo,
      pinnedID: desktop.previewingSourceClip?.id,
      fraction: fraction,
      duration: dur,
      inPoint: sourceTrimRanges[clip.id]?.lowerBound
    )
    switch tap {
    case .pin(let start):
      // The click itself plays the clip (video and audio); a photo has nothing to play.
      if clip.kind != .photo { desktop.sourcePreviewPool.requestAutoplay(for: clip.id) }
      desktop.previewingSourceClip = clip
      desktop.sourcePreviewRange = sourceTrimRanges[clip.id]
      desktop.sourcePreviewSeekTime = start
    case .seek(let t):
      let q = desktop.sourcePreviewPool.scrub(clip: clip, to: t, knownDuration: dur, muted: false)
      desktop.sourcePreviewSeekTime = q
    case .keep:
      break
    }
  }

  /// Unified Import dropdown choices (files, Photos, stock, and camera — no buried right-click).
  @ViewBuilder private var importChoices: some View {
    Button(action: actions.importMedia) {
      Label("Import Files… (⌘O)", systemImage: "folder")
    }
    Button(action: actions.importFromPhotos) {
      Label("Photos…", systemImage: "photo.on.rectangle")
    }
    Button(action: actions.openStockLibrary) {
      Label("Stock Library…", systemImage: "film.stack")
    }
    Button(action: actions.openCamera) {
      Label("Record Camera…", systemImage: "camera.aperture")
    }
    Divider()
    Button { mediaSection = "Library" } label: {
      Label("Backgrounds Library", systemImage: "square.grid.2x2")
    }
  }

  private func mediaBin(showInlineFilters: Bool) -> some View {
    let folders = mediaFolderNames
    let showFoldersAtRoot = selectedFolder == nil && search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !folders.isEmpty
    let clips = filteredClips
    let usedIDs = usedClipIDs
    return VStack(spacing: 7) {
      // Search bar
      searchFieldInline("Search media…")
        .padding(.horizontal, 10)

      // Unified Media Toolbar: + Import ▾ dropdown (left) | Grid/List View · Sort · Filter (right)
      HStack(spacing: 5) {
        let importLabel = HStack(spacing: 4) {
          Image(systemName: "plus.circle.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(MacTheme.accentText)
          Text("Import").font(.system(size: 11, weight: .semibold)).foregroundStyle(MacTheme.textPrimary)
          Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(MacTheme.textMuted)
        }
        .padding(.horizontal, 8).frame(height: 24)
        .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
        Menu { importChoices } label: { importLabel }
          .menuStyle(.button)
          .buttonStyle(.plain)
          .accessibilityIdentifier("mac.browser.import")

        Spacer(minLength: 4)

        Button {
          desktop.mediaAudioSkim.toggle()
        } label: {
          Image(systemName: desktop.mediaAudioSkim ? "speaker.wave.2.fill" : "speaker.slash")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(desktop.mediaAudioSkim ? MacTheme.accentText : MacTheme.textSecondary)
            .padding(.horizontal, 6).frame(height: 22)
            .background(desktop.mediaAudioSkim ? MacTheme.accent.opacity(0.14) : MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
            .overlay(
              RoundedRectangle(cornerRadius: 4)
                .strokeBorder(desktop.mediaAudioSkim ? MacTheme.accent.opacity(0.45) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .help(desktop.mediaAudioSkim ? "Hover Audio Skimming: On (plays scrubbed audio on Media Bin hover)" : "Hover Audio Skimming: Off (click to hear audio while hovering clips)")
        .accessibilityLabel(desktop.mediaAudioSkim ? "Hover audio skimming on" : "Hover audio skimming off")
        .accessibilityIdentifier("mac.browser.audioSkim")

        // View switcher: Grid vs List mini-timeline
        Menu {
          ForEach(MacMediaViewMode.allCases) { mode in
            Button { desktop.mediaViewMode = mode } label: {
              HStack {
                Label(mode.rawValue, systemImage: mode == .grid ? "square.grid.2x2" : "list.bullet.below.rectangle")
                if desktop.mediaViewMode == mode { Image(systemName: "checkmark") }
              }
            }
          }
        } label: {
          HStack(spacing: 2) {
            Image(systemName: desktop.mediaViewMode == .grid ? "square.grid.2x2" : "list.bullet.below.rectangle")
              .font(.system(size: 10.5, weight: .medium))
            Image(systemName: "chevron.down")
              .font(.system(size: 7.5, weight: .bold))
          }
          .foregroundStyle(MacTheme.textSecondary)
          .padding(.horizontal, 6).frame(height: 22)
          .background(MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .help("Switch between Grid and List view")

        // Sort dropdown
        Menu {
          ForEach(MacMediaSort.allCases) { s in
            Button { desktop.mediaSort = s } label: {
              if desktop.mediaSort == s { Label(s.rawValue, systemImage: "checkmark") } else { Text(s.rawValue) }
            }
          }
        } label: {
          HStack(spacing: 3) {
            Text("Sort").font(.system(size: 10, weight: .medium))
            Image(systemName: "arrow.up.arrow.down").font(.system(size: 8.5))
          }
          .foregroundStyle(MacTheme.textSecondary)
          .padding(.horizontal, 6).frame(height: 22)
          .background(MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .help("Sort Media")

        // Filter dropdown (All / Video / Photo / Audio)
        Menu {
          ForEach(MediaFilter.allCases, id: \.self) { f in
            Button { mediaSection = "Local"; mediaFilter = f } label: {
              let title = f == .all ? "All" : f.rawValue
              if mediaFilter == f { Label(title, systemImage: "checkmark") } else { Text(title) }
            }
          }
        } label: {
          HStack(spacing: 3) {
            Text(mediaFilter == .all ? "All" : mediaFilter.rawValue).font(.system(size: 10, weight: .medium))
            Image(systemName: "line.3.horizontal.decrease").font(.system(size: 8.5))
          }
          .foregroundStyle(mediaFilter == .all ? MacTheme.textSecondary : MacTheme.accentText)
          .padding(.horizontal, 6).frame(height: 22)
          .background(MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .help("Filter by Media Type")
      }
      .padding(.horizontal, 10)

      if showInlineFilters {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 4) {
            ForEach(MediaFilter.allCases, id: \.self) { f in
              let active = mediaSection == "Local" && mediaFilter == f
              Button { mediaSection = "Local"; mediaFilter = f } label: {
                Text(f.rawValue)
                  .font(.system(size: 10.5, weight: active ? .semibold : .regular))
                  .foregroundStyle(active ? MacTheme.accentText : MacTheme.textSecondary)
                  .padding(.horizontal, 8).padding(.vertical, 3)
                  .background(active ? MacTheme.toggleWell : MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
              }
              .buttonStyle(.plain)
            }
            Button { mediaSection = "Library" } label: {
              Text("Backgrounds")
                .font(.system(size: 10.5, weight: mediaSection == "Library" ? .semibold : .regular))
                .foregroundStyle(mediaSection == "Library" ? MacTheme.accentText : MacTheme.textSecondary)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(mediaSection == "Library" ? MacTheme.toggleWell : MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
          }
          .padding(.horizontal, 10)
        }
      }

      if mediaSection == "Library" {
        mediaLibraryBackgroundsPane
      } else if clips.isEmpty && !showFoldersAtRoot {
        if selectedFolder != nil {
          mediaBreadcrumbRow(clips: clips)
        }
        let searching = !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let emptyOpenFolder = selectedFolder != nil && !searching && mediaFilter == .all
        let emptyHint = visibleStoreClips.isEmpty ? "Drag & drop folders, videos,\nphotos, or audio here" : "No matching media"
        VStack(spacing: 10) {
          Spacer()
          Image(systemName: "arrow.down.doc")
            .font(.system(size: 26, weight: .light))
            .foregroundStyle(MacTheme.textMuted)
          Text(emptyOpenFolder ? "This folder is empty" : emptyHint)
            .font(.system(size: 11.5))
            .multilineTextAlignment(.center)
            .foregroundStyle(MacTheme.textMuted)
          Menu {
            importChoices
          } label: {
            HStack(spacing: 5) {
              Image(systemName: "plus").font(.system(size: 11, weight: .bold))
              Text("Import").font(.system(size: 11.5, weight: .semibold))
              Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold))
            }
            .foregroundStyle(MacTheme.accentForeground)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
          }
          .menuStyle(.button)
          .buttonStyle(.plain)
          Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 12)
        .contentShape(Rectangle())
        .contextMenu {
          // (folders sit side by side under All, so a new one is made from there)
          if selectedFolder == nil {
            Button("New Folder") { createEmptyFolder() }
          }
        }
      } else {
        mediaBreadcrumbRow(clips: clips)

        ScrollView(.vertical) {
          if desktop.mediaViewMode == .list {
            LazyVStack(spacing: 8) {
              if showFoldersAtRoot {
                ForEach(folders, id: \.self) { name in
                  mediaFolderListRow(name: name, count: visibleStoreClips.filter { desktop.mediaFolders[$0.id] == name }.count)
                }
              }
              ForEach(clips) { clip in
                let isPicked = selectedMediaIDs.contains(clip.id)
                mediaListRow(clip, orderedClips: clips, isAdded: usedIDs.contains(clip.id), isPicked: isPicked, folders: folders)
              }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
          } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 94, maximum: 144), spacing: 10)], spacing: 10) {
              if showFoldersAtRoot {
                ForEach(folders, id: \.self) { name in
                  mediaFolderGridCard(name: name, count: visibleStoreClips.filter { desktop.mediaFolders[$0.id] == name }.count)
                }
              }
              ForEach(clips) { clip in
                let isPicked = selectedMediaIDs.contains(clip.id)
                mediaCard(clip, orderedClips: clips, isAdded: usedIDs.contains(clip.id), isPicked: isPicked, folders: folders)
                  .overlay(alignment: .topTrailing) {
                    if isPicked || !selectedMediaIDs.isEmpty {
                      Button {
                        if isPicked { selectedMediaIDs.remove(clip.id) } else { selectedMediaIDs.insert(clip.id) }
                      } label: {
                        Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                          .font(.system(size: 13, weight: .semibold))
                          .foregroundStyle(isPicked ? MacTheme.accent : .white.opacity(0.9))
                          .frame(width: 18, height: 18)
                          .background(Circle().fill(Color.black.opacity(0.65)))
                      }
                      .buttonStyle(.plain)
                      .padding(4)
                    }
                  }
                  .overlay(
                    RoundedRectangle(cornerRadius: 6)
                      .strokeBorder(isPicked ? MacTheme.accent : Color.clear, lineWidth: 2)
                      .allowsHitTesting(false)
                  )
              }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 10)
          }
        }
        .contextMenu {
          // Right-click on empty bin space (the cards and folders keep their own menus)
          if selectedFolder == nil {
            Button("New Folder") { createEmptyFolder() }
          }
        }

        let pickedClips = clips.filter { selectedMediaIDs.contains($0.id) }
        if !pickedClips.isEmpty {
          HStack(spacing: 6) {
            Text("\(pickedClips.count) selected")
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(MacTheme.textPrimary)
            Spacer(minLength: 4)
            Button {
              if let first = pickedClips.first { createFolderWithSelection(fallback: first) }
            } label: {
              Image(systemName: "folder.badge.plus")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(MacTheme.textPrimary)
                .frame(width: 24, height: 24)
                .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .help("New Folder with Selected Items")

            Button {
              actions.addClipsToMain(pickedClips.map { ($0, sourceTrimRanges[$0.id]) })
              selectedMediaIDs.removeAll()
            } label: {
              Text("Add to Timeline")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(MacTheme.accentForeground)
                .padding(.horizontal, 9).frame(height: 24)
                .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)

            if !model.laneShape.noPieces && pickedClips.contains(where: { $0.kind != .audio }) {
              Button {
                let ovItems = pickedClips.filter { $0.kind != .audio }.map { ($0, sourceTrimRanges[$0.id]) }
                actions.addClipsAsOverlay(ovItems)
                selectedMediaIDs.removeAll()
              } label: {
                Text("As Overlay")
                  .font(.system(size: 10.5, weight: .medium))
                  .foregroundStyle(MacTheme.textPrimary)
                  .padding(.horizontal, 8).frame(height: 24)
                  .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
              }
              .buttonStyle(.plain)
            }

            Button {
              requestRemoveClips(pickedClips)
            } label: {
              Image(systemName: "trash")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color(red: 0.96, green: 0.36, blue: 0.36))
                .frame(width: 24, height: 24)
                .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
            .help("Remove Selected from Project (⌫)")

            Button { selectedMediaIDs.removeAll() } label: {
              Image(systemName: "xmark")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(MacTheme.textMuted)
                .frame(width: 20, height: 24)
            }
            .buttonStyle(.plain)
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 6)
          .background(MacTheme.headerBg)
          .overlay(alignment: .top) { Rectangle().fill(MacTheme.hairline).frame(height: 1) }
        }
      }
    }
    .padding(.top, 8)
    .alert("Rename Folder", isPresented: Binding(get: { renamingFolder != nil }, set: { if !$0 { renamingFolder = nil } })) {
      TextField("Folder name", text: $renameFolderDraft)
      Button("Cancel", role: .cancel) { renamingFolder = nil }
      Button("Save") {
        if let old = renamingFolder { renameFolder(old, to: renameFolderDraft) }
        renamingFolder = nil
      }
    }
    .overlay {
      if dropTargeted {
        RoundedRectangle(cornerRadius: 6)
          .strokeBorder(MacTheme.accent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
          .background(MacTheme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
          .padding(6)
          .allowsHitTesting(false)
      }
    }
    .background {
      MacFinderFileDropCatcher(
        onTargeted: { targeted, _ in dropTargeted = targeted },
        onDrop: { urls, _ in await actions.addMediaFiles(urls, selectedFolder) }
      )
    }
    .task(id: visibleStoreClips.map(\.id)) {
      await loadMediaMetadata()
    }
    // The open folder is gone (its last clip left or was deleted): back to All, not stranded inside it.
    .onChange(of: mediaFolderNames) { _, names in
      selectedFolder = MacMediaFolders.openFolder(selectedFolder, existing: names)
    }
  }

  /// Breadcrumbs row (`All` or `All ▸ B-Roll`) + Select All / Clear. It is drawn above an open folder that shows no
  /// clips too, so `All` is always there to get back out.
  private func mediaBreadcrumbRow(clips: [ImportedClip]) -> some View {
    HStack(spacing: 4) {
      Button {
        selectedFolder = nil
        selectedMediaIDs.removeAll()
      } label: {
        Text("All")
          .font(.system(size: 10.5, weight: selectedFolder == nil || allBreadcrumbDropTargeted ? .semibold : .regular))
          .foregroundStyle(allBreadcrumbDropTargeted ? MacTheme.accentText : (selectedFolder == nil ? MacTheme.textPrimary : MacTheme.textSecondary))
          .padding(.horizontal, selectedFolder != nil ? 5 : 0)
          .padding(.vertical, 2)
          .background(allBreadcrumbDropTargeted ? MacTheme.accent.opacity(0.20) : Color.clear, in: RoundedRectangle(cornerRadius: 4))
          .overlay(
            RoundedRectangle(cornerRadius: 4)
              .strokeBorder(allBreadcrumbDropTargeted ? MacTheme.accent : Color.clear, lineWidth: 1.5)
          )
      }
      .buttonStyle(.plain)
      .dropDestination(for: String.self) { items, _ in
        dropClipsOutOfFolder(items)
      } isTargeted: { targeted in
        allBreadcrumbDropTargeted = targeted && selectedFolder != nil
      }

      if let folder = selectedFolder {
        Image(systemName: "chevron.right")
          .font(.system(size: 8.5, weight: .semibold))
          .foregroundStyle(MacTheme.textMuted)
        Text(folder)
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(MacTheme.accentText)
          .lineLimit(1)
      }

      Spacer(minLength: 4)

      if selectedFolder == nil {
        Button { createEmptyFolder() } label: {
          Image(systemName: "folder.badge.plus")
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(MacTheme.textMuted)
            .frame(width: 20, height: 18)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("New Folder")
      }

      if clips.count > 1 {
        let allPicked = clips.allSatisfy { selectedMediaIDs.contains($0.id) }
        Button {
          if allPicked {
            selectedMediaIDs.removeAll()
          } else {
            selectedMediaIDs = Set(clips.map(\.id))
          }
        } label: {
          Text(allPicked ? "Clear" : "Select All")
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(allPicked ? MacTheme.accentText : MacTheme.textMuted)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.horizontal, 10)
  }

  private func mediaFolderGridCard(name: String, count: Int) -> some View {
    let targeted = isFolderDropTargeted(name)
    return VStack(spacing: 4) {
      ZStack {
        RoundedRectangle(cornerRadius: 6)
          .fill(targeted ? MacTheme.accent.opacity(0.18) : MacTheme.windowBg)
          .frame(height: 68)
        Image(systemName: "folder.fill")
          .font(.system(size: 34, weight: .regular))
          .foregroundStyle(Color(red: 0.90, green: 0.76, blue: 0.22))
          .scaleEffect(targeted ? 1.08 : 1.0)
        Text("\(count)")
          .font(.system(size: 9, weight: .semibold).monospacedDigit())
          .foregroundStyle(.white.opacity(0.85))
          .padding(.horizontal, 5).padding(.vertical, 1.5)
          .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 3))
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
          .padding(4)
      }
      .overlay(
        RoundedRectangle(cornerRadius: 6)
          .strokeBorder(targeted ? MacTheme.accent : Color.white.opacity(0.06), lineWidth: targeted ? 2 : 1)
      )

      Text(name)
        .font(.system(size: 10.5, weight: targeted ? .semibold : .medium))
        .foregroundStyle(targeted ? MacTheme.accentText : MacTheme.textPrimary)
        .lineLimit(1)
        .frame(maxWidth: .infinity)
    }
    .animation(.easeOut(duration: 0.12), value: targeted)
    .contentShape(Rectangle())
    .onTapGesture {
      selectedFolder = name
      selectedMediaIDs.removeAll()
      folderOpenedAt = Date()
    }
    .dropDestination(for: String.self) { items, _ in
      dropClips(items, ontoFolder: name)
    } isTargeted: { isOver in
      if isOver { clipDropTargetedFolders.insert(name) } else { clipDropTargetedFolders.remove(name) }
    }
    .background {
      MacFinderFileDropCatcher(
        onTargeted: { isOver, _ in
          if isOver { fileDropTargetedFolders.insert(name) } else { fileDropTargetedFolders.remove(name) }
        },
        onDrop: { urls, _ in await actions.addMediaFiles(urls, name) }
      )
    }
    .contextMenu {
      Button("Open Folder") { selectedFolder = name; selectedMediaIDs.removeAll(); folderOpenedAt = Date() }
      Button("Rename…") { renameFolderDraft = name; renamingFolder = name }
      Divider()
      Button("Delete Folder", role: .destructive) { deleteFolder(name) }
    }
    .accessibilityIdentifier("mac.browser.folder.\(name)")
  }

  private func mediaFolderListRow(name: String, count: Int) -> some View {
    let targeted = isFolderDropTargeted(name)
    return HStack(spacing: 8) {
      Image(systemName: "folder.fill")
        .font(.system(size: 16))
        .foregroundStyle(Color(red: 0.90, green: 0.76, blue: 0.22))
        .scaleEffect(targeted ? 1.1 : 1.0)
      Text(name)
        .font(.system(size: 11.5, weight: targeted ? .semibold : .medium))
        .foregroundStyle(targeted ? MacTheme.accentText : MacTheme.textPrimary)
        .lineLimit(1)
      Spacer()
      Text("\(count) item\(count == 1 ? "" : "s")")
        .font(.system(size: 10).monospacedDigit())
        .foregroundStyle(MacTheme.textSecondary)
      Image(systemName: "chevron.right")
        .font(.system(size: 9, weight: .semibold))
        .foregroundStyle(MacTheme.textMuted)
    }
    .padding(.horizontal, 10).padding(.vertical, 7)
    .background(targeted ? MacTheme.accent.opacity(0.18) : MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 5))
    .overlay(
      RoundedRectangle(cornerRadius: 5)
        .strokeBorder(targeted ? MacTheme.accent : Color.white.opacity(0.06), lineWidth: targeted ? 2 : 1)
    )
    .animation(.easeOut(duration: 0.12), value: targeted)
    .contentShape(Rectangle())
    .onTapGesture {
      selectedFolder = name
      selectedMediaIDs.removeAll()
      folderOpenedAt = Date()
    }
    .dropDestination(for: String.self) { items, _ in
      dropClips(items, ontoFolder: name)
    } isTargeted: { isOver in
      if isOver { clipDropTargetedFolders.insert(name) } else { clipDropTargetedFolders.remove(name) }
    }
    .background {
      MacFinderFileDropCatcher(
        onTargeted: { isOver, _ in
          if isOver { fileDropTargetedFolders.insert(name) } else { fileDropTargetedFolders.remove(name) }
        },
        onDrop: { urls, _ in await actions.addMediaFiles(urls, name) }
      )
    }
    .contextMenu {
      Button("Open Folder") { selectedFolder = name; selectedMediaIDs.removeAll(); folderOpenedAt = Date() }
      Button("Rename…") { renameFolderDraft = name; renamingFolder = name }
      Divider()
      Button("Delete Folder", role: .destructive) { deleteFolder(name) }
    }
    .accessibilityIdentifier("mac.browser.folder.\(name)")
  }

  private func usedSourceSpans(for clipID: String, duration: Double?) -> [ClosedRange<Double>] {
    guard let dur = duration, dur > 0.05 else { return [] }
    var raw: [ClosedRange<Double>] = []
    for p in model.cut.pieces where !p.photo && p.clip == clipID {
      let lo = max(0, min(1, p.a / dur))
      let hi = max(lo, min(1, p.b / dur))
      if hi - lo > 0.005 { raw.append(lo...hi) }
    }
    for o in model.cut.clipOverlays where !o.photo && o.clip == clipID {
      let lo = max(0, min(1, o.a / dur))
      let hi = max(lo, min(1, o.b / dur))
      if hi - lo > 0.005 { raw.append(lo...hi) }
    }
    for tr in model.cut.tracks where tr.clip == clipID {
      let lo = max(0, min(1, tr.srcIn / dur))
      let hi = max(lo, min(1, (tr.srcIn + tr.length * max(0.05, tr.speed)) / dur))
      if hi - lo > 0.005 { raw.append(lo...hi) }
    }
    guard !raw.isEmpty else { return [] }
    let sorted = raw.sorted { $0.lowerBound < $1.lowerBound }
    var merged: [ClosedRange<Double>] = [sorted[0]]
    for span in sorted.dropFirst() {
      let last = merged[merged.count - 1]
      if span.lowerBound <= last.upperBound + 0.01 {
        merged[merged.count - 1] = last.lowerBound...max(last.upperBound, span.upperBound)
      } else {
        merged.append(span)
      }
    }
    return merged
  }

  private func mediaCard(_ clip: ImportedClip, orderedClips: [ImportedClip], isAdded: Bool, isPicked: Bool, folders: [String]) -> some View {
    let dur = durations[clip.id] ?? model.mediaUse.sourceLength[clip.id]
    let previewing = desktop.previewingSourceClip?.id == clip.id
    let usedSpans = isAdded ? usedSourceSpans(for: clip.id, duration: dur) : []
    return MacMediaHoverCard(
      clip: clip,
      sourcePreviewPool: desktop.sourcePreviewPool,
      poster: thumbs[clip.id],
      duration: dur,
      filmstrip: model.filmstrip,
      peaks: clip.kind == .audio ? model.waveforms.peaks(clip.id) : nil,
      previewing: previewing,
      pinnedTime: previewing ? desktop.sourcePreviewSeekTime : nil,
      isAdded: isAdded,
      usedSpans: usedSpans,
      trimRange: Binding(
        get: { sourceTrimRanges[clip.id] },
        set: { next in
          sourceTrimRanges[clip.id] = next
          if desktop.previewingSourceClip?.id == clip.id {
            desktop.sourcePreviewRange = next
          }
        }
      ),
      onScrubSource: { t in
        desktop.hoverPreviewClip = nil
        desktop.hoverPreviewSeekTime = nil
        if desktop.previewingSourceClip?.id != clip.id {
          model.pause()
          desktop.previewingSourceClip = clip
          desktop.sourcePreviewRange = sourceTrimRanges[clip.id]
        }
        let q = desktop.sourcePreviewPool.scrub(clip: clip, to: t, knownDuration: dur, muted: false)
        desktop.sourcePreviewSeekTime = q
      },
      onHoverScrub: { t in
        if let t {
          // The pinned clip keeps its own playhead: only a click moves it, so the pointer passing over must not.
          if desktop.previewingSourceClip?.id == clip.id {
            if desktop.hoverPreviewClip != nil {
              desktop.hoverPreviewClip = nil
              desktop.hoverPreviewSeekTime = nil
            }
            return
          }
          if model.playing { model.pause() }
          let q = desktop.sourcePreviewPool.scrub(clip: clip, to: t, knownDuration: dur, muted: !desktop.mediaAudioSkim)
          if desktop.hoverPreviewClip?.id != clip.id { desktop.hoverPreviewClip = clip }
          desktop.hoverPreviewSeekTime = q
        } else if desktop.hoverPreviewClip?.id == clip.id {
          desktop.hoverPreviewClip = nil
          desktop.hoverPreviewSeekTime = nil
        }
      },
      onPreview: { fraction in
        handleClipTap(clip, orderedClips: orderedClips, fraction: fraction)
      },
      onAddMain: { range in
        desktop.hoverPreviewClip = nil
        desktop.hoverPreviewSeekTime = nil
        desktop.previewingSourceClip = nil
        desktop.sourcePreviewRange = nil
        desktop.sourcePreviewSeekTime = nil
        actions.addClipToMain(clip, range)
      },
      onAddOverlay: { range in
        desktop.hoverPreviewClip = nil
        desktop.hoverPreviewSeekTime = nil
        desktop.previewingSourceClip = nil
        desktop.sourcePreviewRange = nil
        desktop.sourcePreviewSeekTime = nil
        actions.addClipAsOverlay(clip, range)
      },
      onReplaceSelected: (model.selected != nil || model.selectedClipOverlay != nil) ? {
        desktop.hoverPreviewClip = nil
        desktop.hoverPreviewSeekTime = nil
        desktop.previewingSourceClip = nil
        actions.replaceSelectedWithClip(clip)
      } : nil,
      customDragPayload: dragPayloadForClip(clip, orderedClips: orderedClips),
      folders: folders,
      inFolder: desktop.mediaFolders[clip.id] != nil,
      onNewFolder: { createFolderWithSelection(fallback: clip) },
      onMoveToFolder: { folder in moveClipsToFolder(folder, fallback: clip) },
      onRemoveFromFolder: {
        let ids: [String] = selectedMediaIDs.contains(clip.id) ? Array(selectedMediaIDs) : [clip.id]
        keepingEmptiedFolders {
          for id in ids { desktop.mediaFolders.removeValue(forKey: id) }
        }
        selectedMediaIDs.removeAll()
        selectedFolder = MacMediaFolders.openFolder(selectedFolder, existing: mediaFolderNames)
      },
      onGetInfo: { infoClip = clip },
      onRevealInFolder: { Self.openContainingFolder(for: clip.file) },
      onRemoveFromProject: {
        let targets: [ImportedClip] = selectedMediaIDs.contains(clip.id)
          ? orderedClips.filter { selectedMediaIDs.contains($0.id) }
          : [clip]
        requestRemoveClips(targets)
      }
    )
  }

  private func mediaListRow(_ clip: ImportedClip, orderedClips: [ImportedClip], isAdded: Bool, isPicked: Bool, folders: [String]) -> some View {
    let dur = durations[clip.id] ?? model.mediaUse.sourceLength[clip.id]
    let previewing = desktop.previewingSourceClip?.id == clip.id
    return MacMediaListRow(
      clip: clip,
      sourcePreviewPool: desktop.sourcePreviewPool,
      poster: thumbs[clip.id],
      duration: dur,
      filmstrip: model.filmstrip,
      peaks: clip.kind == .audio ? model.waveforms.peaks(clip.id) : nil,
      previewing: previewing,
      pinnedTime: previewing ? desktop.sourcePreviewSeekTime : nil,
      isAdded: isAdded,
      isPicked: isPicked,
      trimRange: Binding(
        get: { sourceTrimRanges[clip.id] },
        set: { next in
          sourceTrimRanges[clip.id] = next
          if desktop.previewingSourceClip?.id == clip.id {
            desktop.sourcePreviewRange = next
          }
        }
      ),
      onScrubSource: { t in
        desktop.hoverPreviewClip = nil
        desktop.hoverPreviewSeekTime = nil
        if desktop.previewingSourceClip?.id != clip.id {
          model.pause()
          desktop.previewingSourceClip = clip
          desktop.sourcePreviewRange = sourceTrimRanges[clip.id]
        }
        let q = desktop.sourcePreviewPool.scrub(clip: clip, to: t, knownDuration: dur, muted: false)
        desktop.sourcePreviewSeekTime = q
      },
      onHoverScrub: { t in
        if let t {
          // The pinned clip keeps its own playhead: only a click moves it, so the pointer passing over must not.
          if desktop.previewingSourceClip?.id == clip.id {
            if desktop.hoverPreviewClip != nil {
              desktop.hoverPreviewClip = nil
              desktop.hoverPreviewSeekTime = nil
            }
            return
          }
          if model.playing { model.pause() }
          let q = desktop.sourcePreviewPool.scrub(clip: clip, to: t, knownDuration: dur, muted: !desktop.mediaAudioSkim)
          if desktop.hoverPreviewClip?.id != clip.id { desktop.hoverPreviewClip = clip }
          desktop.hoverPreviewSeekTime = q
        } else if desktop.hoverPreviewClip?.id == clip.id {
          desktop.hoverPreviewClip = nil
          desktop.hoverPreviewSeekTime = nil
        }
      },
      onPreview: { fraction in
        handleClipTap(clip, orderedClips: orderedClips, fraction: fraction)
      },
      onAddMain: { range in
        desktop.hoverPreviewClip = nil
        desktop.hoverPreviewSeekTime = nil
        desktop.previewingSourceClip = nil
        desktop.sourcePreviewRange = nil
        desktop.sourcePreviewSeekTime = nil
        actions.addClipToMain(clip, range)
      },
      onAddOverlay: { range in
        desktop.hoverPreviewClip = nil
        desktop.hoverPreviewSeekTime = nil
        desktop.previewingSourceClip = nil
        desktop.sourcePreviewRange = nil
        desktop.sourcePreviewSeekTime = nil
        actions.addClipAsOverlay(clip, range)
      },
      onReplaceSelected: (model.selected != nil || model.selectedClipOverlay != nil) ? {
        desktop.hoverPreviewClip = nil
        desktop.hoverPreviewSeekTime = nil
        desktop.previewingSourceClip = nil
        actions.replaceSelectedWithClip(clip)
      } : nil,
      customDragPayload: dragPayloadForClip(clip, orderedClips: orderedClips),
      folders: folders,
      inFolder: desktop.mediaFolders[clip.id] != nil,
      onNewFolder: { createFolderWithSelection(fallback: clip) },
      onMoveToFolder: { folder in moveClipsToFolder(folder, fallback: clip) },
      onRemoveFromFolder: {
        let ids: [String] = selectedMediaIDs.contains(clip.id) ? Array(selectedMediaIDs) : [clip.id]
        keepingEmptiedFolders {
          for id in ids { desktop.mediaFolders.removeValue(forKey: id) }
        }
        selectedMediaIDs.removeAll()
        selectedFolder = MacMediaFolders.openFolder(selectedFolder, existing: mediaFolderNames)
      },
      onGetInfo: { infoClip = clip },
      onRevealInFolder: { Self.openContainingFolder(for: clip.file) },
      onRemoveFromProject: {
        let targets: [ImportedClip] = selectedMediaIDs.contains(clip.id)
          ? orderedClips.filter { selectedMediaIDs.contains($0.id) }
          : [clip]
        requestRemoveClips(targets)
      }
    )
  }

  // MARK: - Media › Library Solid & Gradient Backgrounds (Title Cards & Overlays)

  struct LibraryBackgroundItem: Identifiable {
    let id: String
    let name: String
    let colors: [UIColor]
    var previewColors: [Color] { colors.map(Color.init(uiColor:)) }
  }

  static let libraryBackgrounds: [LibraryBackgroundItem] = [
    LibraryBackgroundItem(id: "white", name: "Pure White", colors: [UIColor(red: 0.98, green: 0.98, blue: 0.99, alpha: 1)]),
    LibraryBackgroundItem(id: "black", name: "Matte Black", colors: [UIColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1)]),
    LibraryBackgroundItem(id: "charcoal", name: "Charcoal", colors: [UIColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 1)]),
    LibraryBackgroundItem(id: "cream", name: "Warm Cream", colors: [UIColor(red: 0.96, green: 0.93, blue: 0.87, alpha: 1)]),
    LibraryBackgroundItem(id: "navy", name: "Midnight Navy", colors: [UIColor(red: 0.06, green: 0.10, blue: 0.22, alpha: 1)]),
    LibraryBackgroundItem(id: "forest", name: "Forest Dark", colors: [UIColor(red: 0.06, green: 0.17, blue: 0.13, alpha: 1)]),
    LibraryBackgroundItem(id: "teal-glow", name: "Teal Glow", colors: [UIColor(red: 0.07, green: 0.26, blue: 0.34, alpha: 1), UIColor(red: 0.18, green: 0.65, blue: 0.72, alpha: 1)]),
    LibraryBackgroundItem(id: "sunset", name: "Sunset Peach", colors: [UIColor(red: 0.96, green: 0.44, blue: 0.32, alpha: 1), UIColor(red: 0.98, green: 0.76, blue: 0.36, alpha: 1)]),
    LibraryBackgroundItem(id: "violet", name: "Royal Violet", colors: [UIColor(red: 0.22, green: 0.11, blue: 0.44, alpha: 1), UIColor(red: 0.52, green: 0.25, blue: 0.78, alpha: 1)]),
    LibraryBackgroundItem(id: "slate-grad", name: "Studio Slate", colors: [UIColor(red: 0.11, green: 0.13, blue: 0.18, alpha: 1), UIColor(red: 0.24, green: 0.28, blue: 0.36, alpha: 1)]),
    LibraryBackgroundItem(id: "rose-gold", name: "Rose Gold", colors: [UIColor(red: 0.76, green: 0.42, blue: 0.48, alpha: 1), UIColor(red: 0.94, green: 0.74, blue: 0.64, alpha: 1)]),
    LibraryBackgroundItem(id: "cotton-candy", name: "Cotton Candy Pink", colors: [UIColor(red: 0.96, green: 0.24, blue: 0.68, alpha: 1), UIColor(red: 0.99, green: 0.68, blue: 0.80, alpha: 1)]),
    LibraryBackgroundItem(id: "pastel-blush", name: "Pastel Blush", colors: [UIColor(red: 0.97, green: 0.52, blue: 0.66, alpha: 1), UIColor(red: 0.99, green: 0.78, blue: 0.84, alpha: 1)]),
    LibraryBackgroundItem(id: "bubblegum", name: "Bubblegum Wave", colors: [UIColor(red: 0.92, green: 0.28, blue: 0.56, alpha: 1), UIColor(red: 0.99, green: 0.60, blue: 0.72, alpha: 1)]),
    LibraryBackgroundItem(id: "mint-cream", name: "Mint Cream", colors: [UIColor(red: 0.62, green: 0.93, blue: 0.84, alpha: 1), UIColor(red: 0.90, green: 0.98, blue: 0.94, alpha: 1)]),
    LibraryBackgroundItem(id: "golden", name: "Golden Hour", colors: [UIColor(red: 0.88, green: 0.56, blue: 0.14, alpha: 1), UIColor(red: 0.32, green: 0.14, blue: 0.08, alpha: 1)]),
  ]

  private var mediaLibraryBackgroundsPane: some View {
    ScrollView(.vertical) {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          sectionHeading("Title Cards & Backgrounds")
          Spacer()
          Text("Click to add · Drag to a track · Right-click for Overlay")
            .font(.system(size: 9.5))
            .foregroundStyle(MacTheme.textMuted)
        }

        // Custom Solid Color quick card
        HStack(spacing: 8) {
          ColorPicker("", selection: $customBgColor, supportsOpacity: false)
            .labelsHidden()
            .frame(width: 28, height: 28)
          VStack(alignment: .leading, spacing: 1) {
            Text("Custom Solid Color")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(MacTheme.textPrimary)
            Text("Add a full-frame color card")
              .font(.system(size: 9.5))
              .foregroundStyle(MacTheme.textMuted)
          }
          Spacer()
          Button {
            insertLibraryBackground(name: Self.customBackgroundName(UIColor(customBgColor)), colors: [UIColor(customBgColor)], asOverlay: false)
          } label: {
            Text("+ Main")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(MacTheme.accentForeground)
              .padding(.horizontal, 8).frame(height: 24)
              .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 4))
          }
          .buttonStyle(.plain)
          Button {
            insertLibraryBackground(name: Self.customBackgroundName(UIColor(customBgColor)), colors: [UIColor(customBgColor)], asOverlay: true)
          } label: {
            Text("+ Overlay")
              .font(.system(size: 10, weight: .medium))
              .foregroundStyle(MacTheme.textPrimary)
              .padding(.horizontal, 8).frame(height: 24)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
          }
          .buttonStyle(.plain)
          .disabled(model.laneShape.noPieces)
          .opacity(model.laneShape.noPieces ? 0.45 : 1)
        }
        .padding(8)
        .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))

        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88, maximum: 136), spacing: 10)], spacing: 10) {
          ForEach(Self.libraryBackgrounds) { bg in
            Button {
              insertLibraryBackground(name: bg.name, colors: bg.colors, asOverlay: false)
            } label: {
              VStack(spacing: 4) {
                ZStack(alignment: .bottomTrailing) {
                  RoundedRectangle(cornerRadius: 6)
                    .fill(
                      bg.previewColors.count > 1
                        ? AnyShapeStyle(LinearGradient(colors: bg.previewColors, startPoint: .topLeading, endPoint: .bottomTrailing))
                        : AnyShapeStyle(bg.previewColors[0])
                    )
                    .frame(height: 58)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))

                  Image(systemName: "plus")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Color.black.opacity(0.62), in: Circle())
                    .padding(4)
                }
                Text(bg.name)
                  .font(.system(size: 10, weight: .medium))
                  .foregroundStyle(MacTheme.textSecondary)
                  .lineLimit(1)
              }
            }
            .buttonStyle(.plain)
            .draggable("va-bg:\(bg.id)")
            .contextMenu {
              Button("Add to Main Track") {
                insertLibraryBackground(name: bg.name, colors: bg.colors, asOverlay: false)
              }
              if !model.laneShape.noPieces {
                Button("Add as Overlay") {
                  insertLibraryBackground(name: bg.name, colors: bg.colors, asOverlay: true)
                }
              }
            }
          }
        }
      }
      .padding(.horizontal, 10)
      .padding(.bottom, 10)
    }
  }

  /// A custom colour's background name carries its hex, so each colour is a photo of its own.
  static func customBackgroundName(_ color: UIColor) -> String {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    color.getRed(&r, green: &g, blue: &b, alpha: &a)
    let byte: (CGFloat) -> Int = { Int((max(0, min(1, $0)) * 255).rounded()) }
    return String(format: "Custom Color %02X%02X%02X", byte(r), byte(g), byte(b))
  }

  /// The size of a Library background's picture in a project `width` × `height`: the project's own, within reason.
  static func libraryBackgroundSize(width: Int, height: Int) -> CGSize {
    let w = max(640, min(1920, width > 0 ? width : 1920))
    let h = max(360, min(1920, height > 0 ? height : 1080))
    return CGSize(width: w, height: h)
  }

  /// The file name (and so the clip id) a Library background keeps in a project: one per name and size, so adding the
  /// same background again uses the photo already there instead of importing another.
  static func libraryBackgroundStem(name: String, size: CGSize) -> String {
    let safeName = name.replacingOccurrences(of: " ", with: "-")
    return "bg-\(safeName)-\(Int(size.width.rounded()))x\(Int(size.height.rounded()))"
  }

  /// The project photo for a Library background: the one made before while its file is still there, else a new PNG
  /// imported into the project. Used by a click on the card and by a drop of it on the timeline.
  static func ensureLibraryBackgroundClip(
    name: String, colors: [UIColor], store: ProjectStore, shape: TimelineCut.Shape
  ) -> ImportedClip? {
    let size = libraryBackgroundSize(width: shape.width, height: shape.height)
    let stem = libraryBackgroundStem(name: name, size: size)
    let made = store.clips.first { clip in
      (clip.id == stem || clip.id.hasPrefix(stem + "-")) && clip.kind == .photo
        && FileManager.default.fileExists(atPath: clip.file.path)
    }
    if let made { return made }
    let fmt = UIGraphicsImageRendererFormat()
    fmt.scale = 1
    fmt.opaque = true
    let img = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
      let rect = CGRect(origin: .zero, size: size)
      if colors.count >= 2,
         let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray, locations: nil) {
        ctx.cgContext.drawLinearGradient(grad, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
      } else {
        (colors.first ?? .black).setFill()
        ctx.fill(rect)
      }
    }
    guard let data = img.pngData() else { return nil }
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(stem).png")
    do { try data.write(to: tmp) } catch { return nil }
    defer { try? FileManager.default.removeItem(at: tmp) }
    return store.importFile(tmp)
  }

  private func insertLibraryBackground(name: String, colors: [UIColor], asOverlay: Bool) {
    let made = Self.ensureLibraryBackgroundClip(name: name, colors: colors, store: model.store, shape: model.cut.shape)
    guard let imported = made else {
      model.show("Couldn't create background card", for: 1.6)
      return
    }
    model.filmstrip.add(imported.id, file: imported.file, photo: true)
    if asOverlay && !model.laneShape.noPieces {
      actions.addClipAsOverlay(imported, nil)
    } else {
      actions.addClipToMain(imported, nil)
    }
  }

  private func loadMediaMetadata() async {
    // Prune only clips removed from the project (never clips temporarily hidden by search or folder filter).
    let allProjectIDs = Set(model.store.clips.map(\.id))
    thumbs = thumbs.filter { allProjectIDs.contains($0.key) }
    durations = durations.filter { allProjectIDs.contains($0.key) }

    let clips = visibleStoreClips
    var toLoad: [(id: String, file: URL, isPhoto: Bool, isAudio: Bool, savedThumb: URL)] = []
    let thumbsDir = model.store.dir.appendingPathComponent("thumbs", isDirectory: true)
    for clip in clips {
      let isPhoto = clip.kind == .photo
      let isAudio = clip.kind == .audio
      if isAudio {
        // Pre-warm audio waveforms immediately in Media Bin so .wav/.m4a files show real waveforms before adding to timeline.
        _ = model.waveforms.peaks(clip.id)
        if durations[clip.id] != nil { continue }
      } else {
        model.filmstrip.add(clip.id, file: clip.file, photo: isPhoto)
        if thumbs[clip.id] != nil && (isPhoto || durations[clip.id] != nil) { continue }
      }
      toLoad.append((clip.id, clip.file, isPhoto, isAudio, thumbsDir.appendingPathComponent("\(clip.id).jpg")))
    }
    guard !toLoad.isEmpty else { return }

    // Load up to 4 Media Bin thumbnails/durations concurrently off the main thread.
    let concurrency = 4
    var nextIndex = 0
    await withTaskGroup(of: (String, UIImage?, Double?).self) { group in
      func enqueueNext() {
        guard nextIndex < toLoad.count else { return }
        let item = toLoad[nextIndex]
        nextIndex += 1
        group.addTask(priority: .utility) {
          guard !Task.isCancelled else { return (item.id, nil, nil) }
          if item.isPhoto {
            return (item.id, PhotoLoader.load(item.file, maxSide: 280).map(UIImage.init(cgImage:)), nil)
          }
          let asset = AVURLAsset(url: item.file)
          let dur = (try? await asset.load(.duration).seconds).flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
          guard !Task.isCancelled else { return (item.id, nil, nil) }
          if item.isAudio {
            return (item.id, nil, dur)
          }
          if let existing = UIImage(contentsOfFile: item.savedThumb.path) {
            return (item.id, existing, dur)
          }
          let gen = AVAssetImageGenerator(asset: asset)
          gen.appliesPreferredTrackTransform = true
          gen.maximumSize = CGSize(width: 280, height: 180)
          let cg = try? await gen.image(at: CMTime(seconds: min(0.5, (dur ?? 0) * 0.25), preferredTimescale: 600)).image
          guard !Task.isCancelled else { return (item.id, nil, nil) }
          return (item.id, cg.map(UIImage.init(cgImage:)), dur)
        }
      }
      var pendingThumbs: [String: UIImage] = [:]
      var pendingDurations: [String: Double] = [:]
      for _ in 0..<min(concurrency, toLoad.count) { enqueueNext() }
      for await (id, img, dur) in group {
        if Task.isCancelled { group.cancelAll(); return }
        if let img { pendingThumbs[id] = img }
        if let dur { pendingDurations[id] = dur }
        if pendingThumbs.count + pendingDurations.count >= 6 {
          for (k, v) in pendingThumbs { thumbs[k] = v }
          for (k, v) in pendingDurations { durations[k] = v }
          pendingThumbs.removeAll(keepingCapacity: true)
          pendingDurations.removeAll(keepingCapacity: true)
        }
        enqueueNext()
      }
      if !pendingThumbs.isEmpty {
        for (k, v) in pendingThumbs { thumbs[k] = v }
      }
      if !pendingDurations.isEmpty {
        for (k, v) in pendingDurations { durations[k] = v }
      }
    }
  }

  // MARK: - Audio Pane (Inline Sound FX & Audio Tools)

  private func audioPane(showInlineFilters: Bool) -> some View {
    VStack(spacing: 0) {
      if let extra = EditorHostRuntime.shared.extraAudioBrowserSections(model: model, desktop: desktop) {
        extra
      }
      MacDesktopAudioBrowserView(
        model: model,
        section: $audioSection,
        showSectionStrip: showInlineFilters,
        actions: actions
      )
    }
  }

  // MARK: - Text Pane (Default Text + One-Click & Draggable Text Effects & Text Templates)

  private func textPane(showInlineFilters: Bool) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      if showInlineFilters {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 4) {
            ForEach(Offered.textEffects ? ["Add Text", "Effects", "Templates"] : ["Add Text", "Templates"], id: \.self) { sec in
              Button { textSection = sec } label: {
                Text(sec)
                  .font(.system(size: 10.5, weight: textSection == sec ? .semibold : .regular))
                  .foregroundStyle(textSection == sec ? MacTheme.accentText : MacTheme.textSecondary)
                  .padding(.horizontal, 8).padding(.vertical, 3.5)
                  .background(textSection == sec ? MacTheme.toggleWell : MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, 10)
          .padding(.top, 8)
        }
      }

      if textSection == "Effects" {
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            sectionHeading("Text Effects")
            Spacer()
            Text((model.selectedText == nil ? "Click to preview, + or drag to add" : "Click to preview, + to apply"))
              .font(.system(size: 10))
              .foregroundStyle(MacTheme.textMuted)
          }
          .padding(.horizontal, 10)
          .padding(.top, 8)

          MacTextEffectsBrowserGrid(model: model, ensureTextSelected: actions.ensureTextSelected, tries: true)
            .padding(.horizontal, 8)
        }
      } else if textSection == "Templates" {
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            sectionHeading("Text Templates")
            Spacer()
            Text((model.selectedText == nil ? "Click to preview, + or drag to add" : "Click to preview, + to apply"))
              .font(.system(size: 10))
              .foregroundStyle(MacTheme.textMuted)
          }
          .padding(.horizontal, 10)
          .padding(.top, 8)

          MacTextTemplatesBrowserGrid(model: model, ensureTextSelected: actions.ensureTextSelected, tries: true)
            .padding(.horizontal, 6)
        }
      } else {
        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: 8) {
            sectionHeading("Default Text")
            Button(action: actions.addText) {
              ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 6)
                  .fill(MacTheme.windowBg)
                  .frame(height: 76)
                  .overlay {
                    VStack(spacing: 3) {
                      Text("Default text")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(MacTheme.textPrimary)
                      Text("Click or drag to timeline")
                        .font(.system(size: 10))
                        .foregroundStyle(MacTheme.textMuted)
                    }
                  }
                Image(systemName: "plus")
                  .font(.system(size: 9.5, weight: .bold))
                  .foregroundStyle(MacTheme.accentForeground)
                  .frame(width: 20, height: 20)
                  .background(MacTheme.accent, in: Circle())
                  .padding(6)
              }
            }
            .buttonStyle(.plain)
            .draggable("va-text:default")

            sectionHeading("Captions & Script").padding(.top, 4)
            browserActionRow("Auto Captions", subtitle: "Transcribe speech into timed captions", icon: "captions.bubble.fill") {
              desktop.browserTab = .captions
              captionSection = "Auto"
            }
            browserActionRow("Add from Script", subtitle: "Type or paste script to generate captions", icon: "text.bubble", action: actions.openAddCaptions)
            if model.captionListOpens {
              browserActionRow("Edit Current Captions", subtitle: "Review, retime & restyle caption lines", icon: "list.bullet.rectangle", action: actions.openEditCaptions)
            }
            browserActionRow("Edit by Transcript", subtitle: "Cut video by deleting spoken words", icon: "text.quote", action: actions.openTranscript)
          }
          .padding(10)
        }
      }
    }
  }

  // MARK: - Stickers Pane (Shapes, Own Pictures + Drag to Timeline)

  private var stickersPane: some View {
    VStack(spacing: 0) {
      if let extra = EditorHostRuntime.shared.extraStickerBrowserSections(model: model, desktop: desktop) {
        extra
      }
      MacDesktopStickersBrowserView(model: model, startDrawing: actions.startDrawing)
    }
  }

  // MARK: - Effects Pane (Effect Hubs + Selected Clip Targeting)

  private static let effectHubs = [
    "Favorites", "All", "Trending & Glow", "Camera & Lens", "Retro & Film", "Motion & Glitch", "Color & Light", "Stylize & Fun"
  ]

  private static func effectHub(for category: String) -> String {
    let c = category.lowercased()
    if c.contains("trend") || c.contains("glow") || c.contains("spark") || c.contains("star") || c.contains("night") || c.contains("party") || c.contains("love") {
      return "Trending & Glow"
    }
    if c.contains("lens") || c.contains("camera") || c.contains("blur") || c.contains("focus") || c.contains("open") || c.contains("close") || c.contains("basic") || c.contains("frame") {
      return "Camera & Lens"
    }
    if c.contains("retro") || c.contains("film") || c.contains("vintage") || c.contains("vhs") || c.contains("tv") || c.contains("dv") || c.contains("grain") || c.contains("texture") {
      return "Retro & Film"
    }
    if c.contains("glitch") || c.contains("motion") || c.contains("shake") || c.contains("distort") || c.contains("split") || c.contains("zoom") || c.contains("speed") {
      return "Motion & Glitch"
    }
    if c.contains("light") || c.contains("color") || c.contains("shadow") || c.contains("mood") || c.contains("nature") || c.contains("weather") {
      return "Color & Light"
    }
    return "Stylize & Fun"
  }

  private var effectCategories: [String] {
    Self.effectHubs
  }

  private var effectFavorites: KeptList {
    KeptList(stored: CreatorEffects.current(KeptList(stored: effectFavoriteIDs).ids).joined(separator: ","))
  }

  private func toggleEffectFavorite(_ id: String) {
    var f = effectFavorites
    _ = f.toggle(id)
    effectFavoriteIDs = f.stored
  }

  private var filteredEffects: [CreatorEffects.Template] {
    let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if effectCategory == "Favorites" && q.isEmpty {
      let favIDs = effectFavorites.ids
      return favIDs.compactMap { id in CreatorEffects.offered.first { $0.id == id } }
    }
    if effectCategory == "Recents" && q.isEmpty {
      return MacCreativeRecents.shared.effects.compactMap { id in CreatorEffects.offered.first { $0.id == id } }
    }
    return CreatorEffects.offered.filter { t in
      if effectCategory != "All" && effectCategory != "Favorites" && effectCategory != "Recents" {
        let matchesHub = Self.effectHub(for: t.category) == effectCategory || t.category == effectCategory
        if !matchesHub { return false }
      }
      if !q.isEmpty {
        let hay = ([t.name, t.category, t.summary] + (t.words ?? [])).joined(separator: " ").lowercased()
        if !hay.contains(q) { return false }
      }
      return true
    }
  }

  private func effectsPane(showInlineFilters: Bool) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      searchField("Search video effects…")
      if showInlineFilters {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 4) {
            ForEach(effectCategories, id: \.self) { cat in
              Button { effectCategory = cat } label: {
                Text(cat)
                  .font(.system(size: 10.5, weight: effectCategory == cat ? .semibold : .regular))
                  .foregroundStyle(effectCategory == cat ? MacTheme.accentText : MacTheme.textSecondary)
                  .padding(.horizontal, 8).padding(.vertical, 3)
                  .background(effectCategory == cat ? MacTheme.toggleWell : MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, 10)
        }
      }

      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 8) {
          sectionHeading(effectCategory)
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 82, maximum: 118), spacing: 10)], spacing: 10) {
            ForEach(filteredEffects) { t in
              let selectedClipEffect = model.selected.flatMap { model.cut.pieces.indices.contains($0) ? (model.ownEffect(of: .clip($0))?.kind == t.id) : false } ?? false
              let selectedOverlayEffect = model.selectedClipOverlay.flatMap { model.cut.clipOverlays.indices.contains($0) ? (model.ownEffect(of: .overlay(model.cut.clipOverlays[$0].tag.value))?.kind == t.id) : false } ?? false
              let isActive = selectedClipEffect || selectedOverlayEffect || (model.selectedEffectIndex.flatMap { model.cut.creatorEffects.indices.contains($0) ? model.cut.creatorEffects[$0].kind : nil } == t.id)
              let trying = model.isTrying("effect:\(t.id)")
              let starred = effectFavorites.ids.contains(t.id)
              // (a tap tries it on the video, its + attaches to the selected clip/overlay or adds a timeline effect block)
              let locked = EditorHostRuntime.shared.isAssetLocked(.effect, id: t.id, builtIn: true)
              MacLookTile(id: "effect.\(t.id)", title: t.name, active: isActive, trying: trying, tryIt: {
                guard EditorHostRuntime.shared.requestAssetAccess(.effect, id: t.id, builtIn: true) else { return }
                model.tryEffect(t)
              }) {
                guard EditorHostRuntime.shared.requestAssetAccess(.effect, id: t.id, builtIn: true) else { return }
                model.endLookTrial()
                MacCreativeRecents.shared.record(t.id, kind: .effects)
                if let ovIdx = model.selectedClipOverlay, model.cut.clipOverlays.indices.contains(ovIdx) {
                  let owner = EffectOwner.overlay(model.cut.clipOverlays[ovIdx].tag.value)
                  if model.pickOwnEffect(t, on: owner) {
                    desktop.revealOwnEffectControls()
                  }
                } else if let pieceIdx = model.selected, model.cut.pieces.indices.contains(pieceIdx), !model.cut.pieces[pieceIdx].isGap {
                  if model.pickOwnEffect(t, on: .clip(pieceIdx)) {
                    desktop.revealOwnEffectControls()
                  }
                } else {
                  model.openEffects()
                  model.openEffectPicker()
                  model.pickEffect(t)
                  let pickedID = model.effectPicked
                  model.closeBlockPanel()
                  model.effectsOpen = false
                  if let id = pickedID { model.selectedBlock = .effect(id) }
                }
              } card: {
                MacPreviewCard(title: t.name, icon: "sparkles", tint: BlockLanes.effectColor,
                               active: isActive, previewID: t.id, thumb: nil, trying: trying)
              }
              .overlay(alignment: .topTrailing) {
                Button { toggleEffectFavorite(t.id) } label: {
                  Image(systemName: starred ? "star.fill" : "star")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(starred ? VA.gold : .white.opacity(0.65))
                    .frame(width: 17, height: 17)
                    .background(Color.black.opacity(0.55), in: Circle())
                    .frame(width: 17, height: 17)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(4)
              }
              .overlay(alignment: .topLeading) {
                if locked {
                  Image(systemName: "lock.fill")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 17, height: 17)
                    .background(Color.black.opacity(0.6), in: Circle())
                    .padding(4)
                }
              }
              .disabled(model.laneShape.noPieces)
              .draggable("va-effect:\(t.id)")
              .help(t.summary)
            }
          }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
      }
    }
    .padding(.top, 8)
  }

  // MARK: - Filters Pane (Favorites + Recents + Groups)

  private var filterFavorites: KeptList { KeptList(stored: filterFavoriteIDs) }
  private var filterRecents: [String] {
    filterRecentIDs.split(separator: ",").map(String.init).filter { !$0.isEmpty }
  }

  private func filterKey(name: String, builtIn: Bool) -> String {
    "\(builtIn ? "1" : "0"):\(name)"
  }

  private func toggleFilterFavorite(name: String, builtIn: Bool) {
    var f = filterFavorites
    _ = f.toggle(filterKey(name: name, builtIn: builtIn))
    filterFavoriteIDs = f.stored
  }

  private func recordRecentFilter(name: String, builtIn: Bool) {
    let key = filterKey(name: name, builtIn: builtIn)
    var list = filterRecents.filter { $0 != key }
    list.insert(key, at: 0)
    filterRecentIDs = list.prefix(12).joined(separator: ",")
  }

  private var filterGroups: [String] {
    var seen = Set<String>()
    var out = ["★ Favorites", "Recents", "All"]
    if !MyLooks.shared.names.isEmpty { out.append("My Looks") }
    for f in Filters.all {
      if seen.insert(f.group).inserted { out.append(f.group) }
    }
    return out
  }

  private var filteredFilters: [Filters.Filter] {
    let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if filterGroup == "★ Favorites" && q.isEmpty {
      let favSet = Set(filterFavorites.ids)
      return Filters.all.filter { favSet.contains(filterKey(name: $0.name, builtIn: true)) }
    }
    if filterGroup == "Recents" && q.isEmpty {
      let byName = Dictionary(uniqueKeysWithValues: Filters.all.map { ($0.name, $0) })
      return filterRecents.compactMap { key -> Filters.Filter? in
        guard key.hasPrefix("1:") else { return nil }
        return byName[String(key.dropFirst(2))]
      }
    }
    return Filters.all.filter { f in
      if filterGroup != "All" && filterGroup != "My Looks" && filterGroup != "★ Favorites" && filterGroup != "Recents", f.group != filterGroup { return false }
      if !q.isEmpty {
        return f.name.lowercased().contains(q) || f.group.lowercased().contains(q)
      }
      return true
    }
  }

  private func filtersPane(showInlineFilters: Bool) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      searchField("Search filters & looks…")
      if showInlineFilters {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 4) {
            ForEach(filterGroups, id: \.self) { g in
              Button { filterGroup = g } label: {
                Text(g)
                  .font(.system(size: 10.5, weight: filterGroup == g ? .semibold : .regular))
                  .foregroundStyle(filterGroup == g ? MacTheme.accentText : MacTheme.textSecondary)
                  .padding(.horizontal, 8).padding(.vertical, 3)
                  .background(filterGroup == g ? MacTheme.toggleWell : MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, 10)
        }
      }

      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 10) {
          let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
          let filteredLooks = MyLooks.shared.names.filter { q.isEmpty || $0.lowercased().contains(q) }
          if !filteredLooks.isEmpty && (filterGroup == "All" || filterGroup == "My Looks") {
            HStack {
              sectionHeading("My Looks (.cube)")
              Spacer()
              Button("Manage", action: actions.manageLooks)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(MacTheme.accentText)
                .buttonStyle(.plain)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 82, maximum: 118), spacing: 10)], spacing: 10) {
              ForEach(filteredLooks, id: \.self) { name in
                filterTile(name: name, builtIn: false)
              }
            }
          }

          if filterGroup != "My Looks" {
            HStack {
              sectionHeading(filterGroup == "All" ? "Filters" : filterGroup)
              Spacer()
              Button {
                model.openFilterLook(adjust: true, new: true)
                model.filterLookChange(editing: false, name: "Adjustment", kind: "adjust") { _ in }
                model.closeBlockPanel()
                model.filtersOpen = false
              } label: {
                Label("Adjustment Layer", systemImage: "plus")
                  .font(.system(size: 10, weight: .semibold))
                  .foregroundStyle(MacTheme.accentText)
              }
              .buttonStyle(.plain)
              .disabled(model.laneShape.noPieces)
              .help("Add a standalone Adjustment layer at playhead")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 82, maximum: 118), spacing: 10)], spacing: 10) {
              ForEach(filteredFilters, id: \.name) { f in
                filterTile(name: f.name, builtIn: true)
              }
            }
          }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
      }
    }
    .padding(.top, 8)
  }

  private func filterTile(name: String, builtIn: Bool) -> some View {
    let isActive: Bool = {
      if let i = model.selected, model.cut.pieces.indices.contains(i) {
        return model.cut.pieces[i].filter == name && model.cut.pieces[i].filterBuiltin == builtIn
      }
      if let j = model.selectedClipOverlay, model.cut.clipOverlays.indices.contains(j) {
        return model.cut.clipOverlays[j].filter == name && model.cut.clipOverlays[j].filterBuiltin == builtIn
      }
      if let j = model.selectedFilterIndex, model.cut.filterBlocks.indices.contains(j) {
        let g = model.cut.filterBlocks[j].grade
        return g.filter == name && g.filterBuiltin == builtIn
      }
      return false
    }()
    let trying = model.isTrying("filter:\(builtIn ? 1 : 0):\(name)")
    let starred = filterFavorites.ids.contains(filterKey(name: name, builtIn: builtIn))
    let locked = EditorHostRuntime.shared.isAssetLocked(.filter, id: name, builtIn: builtIn)
    return MacLookTile(id: "filter.\(name)", title: name, active: isActive, trying: trying,
                       tryIt: {
                         guard EditorHostRuntime.shared.requestAssetAccess(.filter, id: name, builtIn: builtIn) else { return }
                         model.tryFilter(name, builtIn: builtIn)
                       }) {
      guard EditorHostRuntime.shared.requestAssetAccess(.filter, id: name, builtIn: builtIn) else { return }
      model.endLookTrial()
      recordRecentFilter(name: name, builtIn: builtIn)
      if model.selected != nil || model.selectedClipOverlay != nil {
        model.setFilter(name, builtIn: builtIn)
        desktop.inspectorSection = .adjust
        desktop.adjustSubTab = .filter
      } else if !model.laneShape.noPieces {
        let reuseSelectedFilter = model.selectedFilterIndex.map { model.cut.filterBlocks.indices.contains($0) && !model.cut.filterBlocks[$0].isAdjust } ?? false
        if !reuseSelectedFilter {
          model.openFilterLook(adjust: false, new: true)
        }
        model.filterLookChange(editing: false, name: name, kind: "filter", rename: name) { g in
          g.filter = name
          g.filterBuiltin = builtIn
          g.filterAmount = g.filterAmount ?? 1
        }
        model.closeBlockPanel()
        model.filtersOpen = false
      }
    } card: {
      MacPreviewCard(title: name, icon: "camera.filters", tint: BlockLanes.filterColor,
                     active: isActive, previewID: nil, thumb: model.filterThumb(name, builtIn: builtIn), trying: trying)
    }
    .overlay(alignment: .topTrailing) {
      Button { toggleFilterFavorite(name: name, builtIn: builtIn) } label: {
        Image(systemName: starred ? "star.fill" : "star")
          .font(.system(size: 8.5, weight: .bold))
          .foregroundStyle(starred ? VA.gold : .white.opacity(0.65))
          .frame(width: 17, height: 17)
          .background(Color.black.opacity(0.55), in: Circle())
          .frame(width: 17, height: 17)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .padding(4)
      .help(starred ? "Remove from Favorites" : "Add to Favorites")
    }
    .overlay(alignment: .topLeading) {
      if locked {
        Image(systemName: "lock.fill")
          .font(.system(size: 8.5, weight: .bold))
          .foregroundStyle(.white.opacity(0.9))
          .frame(width: 17, height: 17)
          .background(Color.black.opacity(0.6), in: Circle())
          .padding(4)
      }
    }
    .disabled(model.laneShape.noPieces)
    .draggable("va-filter:\(builtIn ? "1" : "0"):\(name)")
  }

  // MARK: - Transitions Pane

  private func transitionsPane(showInlineFilters: Bool) -> some View {
    let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
    let allKinds = TransitionPanel.tabs.flatMap(\.kinds)
    let kinds: [TransitionPanel.Kind] = {
      if !q.isEmpty { return TransitionPanel.found(q) }
      if transitionTab == "Favorites" {
        return allKinds.filter { favorites.isTransitionFavorite($0.kind) }
      }
      if transitionTab == "Recents" {
        return MacCreativeRecents.shared.transitions.compactMap { id in allKinds.first { $0.kind == id } }
      }
      return TransitionPanel.tabs.first(where: { $0.name == transitionTab })?.kinds ?? []
    }()

    return VStack(alignment: .leading, spacing: 8) {
      searchField("Search transitions…")
      if showInlineFilters && q.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 4) {
            Button { transitionTab = "Favorites" } label: {
              Text("★ Favorites")
                .font(.system(size: 10.5, weight: transitionTab == "Favorites" ? .semibold : .regular))
                .foregroundStyle(transitionTab == "Favorites" ? MacTheme.accentText : MacTheme.textSecondary)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(transitionTab == "Favorites" ? MacTheme.toggleWell : MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
            ForEach(TransitionPanel.tabs, id: \.name) { t in
              Button { transitionTab = t.name } label: {
                Text(t.name)
                  .font(.system(size: 10.5, weight: transitionTab == t.name ? .semibold : .regular))
                  .foregroundStyle(transitionTab == t.name ? MacTheme.accentText : MacTheme.textSecondary)
                  .padding(.horizontal, 8).padding(.vertical, 3)
                  .background(transitionTab == t.name ? MacTheme.toggleWell : MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, 10)
        }
      }

      let hasOverlayJoin = model.cut.clipOverlays.indices.contains { model.cut.clipOverlayJoin(into: $0) != nil }
      if model.cut.pieces.count < 2 && !hasOverlayJoin {
        VStack(spacing: 8) {
          Spacer()
          Image(systemName: "arrow.left.arrow.right").font(.system(size: 22)).foregroundStyle(MacTheme.textMuted)
          Text("Add at least two clips or split a clip\nto apply a transition between cuts.")
            .font(.system(size: 11)).multilineTextAlignment(.center).foregroundStyle(MacTheme.textMuted)
          Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(16)
      } else if kinds.isEmpty && transitionTab == "Favorites" {
        VStack(spacing: 8) {
          Spacer()
          Image(systemName: "star").font(.system(size: 22)).foregroundStyle(MacTheme.textMuted)
          Text("Star any transition to pin it to Favorites.")
            .font(.system(size: 11)).multilineTextAlignment(.center).foregroundStyle(MacTheme.textMuted)
          Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(16)
      } else {
        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: 8) {
            sectionHeading(q.isEmpty ? transitionTab : "Results")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 82, maximum: 118), spacing: 10)], spacing: 10) {
              // Read explicit transition selection (main track OR overlay join) without reading `model.time` at 60Hz.
              let activeCut = model.transitionCut
              let activeOverlayJoin = model.selectedOverlayTransition
              let activeKind: String? = {
                if let ov = activeOverlayJoin, model.cut.clipOverlays.indices.contains(ov) {
                  return model.cut.clipOverlays[ov].transition?.kind
                }
                return activeCut.flatMap { model.cut.pieces.indices.contains($0) ? model.cut.pieces[$0].transition?.kind : nil }
              }()
              ForEach(kinds, id: \.kind) { k in
                let isActive = activeKind == k.kind
                let starred = favorites.isTransitionFavorite(k.kind)
                let trying = model.isTrying("transition:\(k.kind)")
                // (a tap tries it on the cut nearest the playhead, its + adds it to the active main cut OR overlay join)
                let locked = EditorHostRuntime.shared.isAssetLocked(.transition, id: k.kind, builtIn: true)
                MacLookTile(id: "transition.\(k.kind)", title: k.name, active: isActive, trying: trying, tryIt: {
                  guard EditorHostRuntime.shared.requestAssetAccess(.transition, id: k.kind, builtIn: true) else { return }
                  if let ovInto = targetOverlayJoinIndex() {
                    model.addOverlayTransition(k.kind, into: ovInto)
                    model.openOverlayTransition(ovInto)
                    return
                  }
                  let cutIndex = model.transitionCut ?? nearestCutIndex()
                  guard cutIndex >= 1, cutIndex < model.cut.pieces.count else {
                    model.show("Add a transition between two clips", for: 1.6)
                    return
                  }
                  model.tryTransition(k.kind, at: cutIndex)
                }) {
                  guard EditorHostRuntime.shared.requestAssetAccess(.transition, id: k.kind, builtIn: true) else { return }
                  model.endLookTrial()
                  MacCreativeRecents.shared.record(k.kind, kind: .transitions)
                  if let ovInto = targetOverlayJoinIndex() {
                    model.addOverlayTransition(k.kind, into: ovInto)
                    model.openOverlayTransition(ovInto)
                    return
                  }
                  let cutIndex = model.transitionCut ?? nearestCutIndex()
                  guard cutIndex >= 1, cutIndex < model.cut.pieces.count else {
                    model.show("Add a transition between two clips", for: 1.6)
                    return
                  }
                  model.openTransition(cutIndex)
                  let cap = model.cut.transitionCap(cutIndex)
                  model.setTransition(.init(kind: k.kind, dur: min(TimelineCut.defaultLength(k.kind), cap)))
                  model.settleTransition()             // (its step at once: ⌘Z takes it back)
                } card: {
                  MacPreviewCard(title: k.name, icon: k.icon, tint: MacTheme.accent,
                                 active: isActive, previewID: "transition-" + k.kind, thumb: nil, trying: trying)
                }
                .overlay(alignment: .topTrailing) {
                  Button { favorites.toggleTransition(k.kind) } label: {
                    Image(systemName: starred ? "star.fill" : "star")
                      .font(.system(size: 8.5, weight: .bold))
                      .foregroundStyle(starred ? VA.gold : .white.opacity(0.65))
                      .frame(width: 17, height: 17)
                      .background(Color.black.opacity(0.55), in: Circle())
                      .frame(width: 17, height: 17)
                      .contentShape(Rectangle())
                  }
                  .buttonStyle(.plain)
                  .padding(4)
                  .help(starred ? "Remove from Favorites" : "Add to Favorites")
                }
                .overlay(alignment: .topLeading) {
                  if locked {
                    Image(systemName: "lock.fill")
                      .font(.system(size: 8.5, weight: .bold))
                      .foregroundStyle(.white.opacity(0.9))
                      .frame(width: 17, height: 17)
                      .background(Color.black.opacity(0.6), in: Circle())
                      .padding(4)
                  }
                }
                .draggable("va-transition:\(k.kind)")
              }
            }
          }
          .padding(.horizontal, 10)
          .padding(.bottom, 10)
        }
      }
    }
    .padding(.top, 8)
  }

  private func targetOverlayJoinIndex() -> Int? {
    if let explicit = model.selectedOverlayTransition,
       model.cut.clipOverlays.indices.contains(explicit),
       model.cut.clipOverlayJoin(into: explicit) != nil {
      return explicit
    }
    if model.transitionCut != nil { return nil }
    // Prefer overlay join when an overlay is selected or when no main-track cut exists.
    let preferOverlay = model.selectedClipOverlay != nil || nearestCutIndex() == 0
    guard preferOverlay else { return nil }
    if let sel = model.selectedClipOverlay, model.cut.clipOverlays.indices.contains(sel) {
      if model.cut.clipOverlayJoin(into: sel) != nil { return sel }
      // Also check if an overlay joins right after the selected overlay
      if let next = model.cut.clipOverlays.indices.first(where: { model.cut.clipOverlayJoin(into: $0) == sel }) {
        return next
      }
    }
    let joinIndices = model.cut.clipOverlays.indices.filter { model.cut.clipOverlayJoin(into: $0) != nil }
    return joinIndices.min { abs(model.cut.clipOverlays[$0].from - model.time) < abs(model.cut.clipOverlays[$1].from - model.time) }
  }

  private func nearestCutIndex() -> Int {
    let starts = model.cut.starts
    guard starts.count > 1 else { return 0 }
    var best = 1
    var bestDist = Double.infinity
    // (a cut beside a gap takes no transition; 0, which the tiles turn down, when every cut is beside one)
    let pieces = model.cut.pieces
    var found = false
    let at = model.lookTrial?.back ?? model.time         // (where the playhead was before a look's preview moved it)
    for i in 1..<starts.count where !pieces[i].isGap && !pieces[i - 1].isGap {
      let d = abs(starts[i] - at)
      if d < bestDist { bestDist = d; best = i; found = true }
    }
    return found ? best : 0
  }

  // MARK: - Captions Pane (Inline Auto Captions Generator + Visual Templates)

  private func captionsPane(showInlineFilters: Bool) -> some View {
    MacDesktopCaptionsBrowserView(
      model: model,
      desktop: desktop,
      section: $captionSection,
      showInlineFilters: showInlineFilters,
      actions: actions
    )
  }

  // MARK: - Adjustment Layer Pane (Standalone Color Grading Layers + Presets)

  struct AdjustPresetCard: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    let apply: (inout EditDocument.Grade) -> Void
  }

  // (not private: a card dragged to the timeline is looked up by its id where the drop lands)
  static let adjustmentPresets: [AdjustPresetCard] = [
    AdjustPresetCard(id: "cool-water", title: "Cool Blue", subtitle: "Crisp blue water & sky", icon: "drop.fill", tint: Color(red: 0.22, green: 0.65, blue: 0.96)) { g in
      g.temperature = -0.32; g.saturation = 1.14; g.contrast = 1.08
    },
    AdjustPresetCard(id: "warm-sunset", title: "Warm Sunset", subtitle: "Golden hour glow", icon: "sun.max.fill", tint: Color(red: 0.98, green: 0.58, blue: 0.22)) { g in
      g.temperature = 0.30; g.saturation = 1.16; g.highlights = -0.15; g.brightness = 0.06
    },
    AdjustPresetCard(id: "crisp-pop", title: "Crisp Contrast", subtitle: "Punchy clarity & blacks", icon: "circle.lefthalf.filled", tint: Color(red: 0.34, green: 0.75, blue: 0.79)) { g in
      g.contrast = 1.18; g.sharpen = 0.25; g.saturation = 1.10; g.shadows = -0.12
    },
    AdjustPresetCard(id: "film-matte", title: "Soft Matte", subtitle: "Lifted shadows & grain", icon: "film", tint: Color(red: 0.66, green: 0.56, blue: 0.88)) { g in
      g.fade = 0.03; g.grain = 0.16; g.contrast = 0.94; g.temperature = 0.08
    },
    AdjustPresetCard(id: "vivid", title: "Vivid Pop", subtitle: "Rich color & brightness", icon: "sparkles", tint: Color(red: 0.94, green: 0.36, blue: 0.56)) { g in
      g.saturation = 1.24; g.contrast = 1.10; g.brightness = 0.07
    },
    AdjustPresetCard(id: "moody-dark", title: "Moody Dark", subtitle: "Deep shadows & vignette", icon: "moon.fill", tint: Color(red: 0.42, green: 0.52, blue: 0.68)) { g in
      g.exposure = -0.25; g.contrast = 1.16; g.vignette = 0.30; g.temperature = -0.12
    }
  ]

  private func addAdjustmentLayer(name: String, configure: (inout EditDocument.Grade) -> Void) {
    model.addAdjustmentLayer(name: name, configure)
  }

  private func addSavedAdjustmentPreset(_ preset: AdjustPresets.Preset) {
    model.addAdjustmentPreset(preset)
  }

  private func adjustmentPane(showInlineFilters: Bool) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      if showInlineFilters {
        HStack(spacing: 4) {
          ForEach(["Custom", "Presets"], id: \.self) { sec in
            Button { adjustmentSection = sec } label: {
              Text(sec)
                .font(.system(size: 10.5, weight: adjustmentSection == sec ? .semibold : .regular))
                .foregroundStyle(adjustmentSection == sec ? MacTheme.accentText : MacTheme.textSecondary)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(adjustmentSection == sec ? MacTheme.toggleWell : MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
          }
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
      }

      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 12) {
          if adjustmentSection == "Custom" {
            sectionHeading("Adjustment Layer")
            Button {
              addAdjustmentLayer(name: model.cut.nextAdjustName) { _ in }
            } label: {
              VStack(spacing: 8) {
                ZStack {
                  RoundedRectangle(cornerRadius: 7)
                    .fill(LinearGradient(colors: [MacTheme.accent.opacity(0.28), MacTheme.windowBg], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(height: 82)
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(MacTheme.accent.opacity(0.45), lineWidth: 1))
                  VStack(spacing: 5) {
                    Image(systemName: "slider.horizontal.3")
                      .font(.system(size: 20, weight: .medium))
                      .foregroundStyle(MacTheme.accentText)
                    Text("Custom Adjustment")
                      .font(.system(size: 11.5, weight: .semibold))
                      .foregroundStyle(MacTheme.textPrimary)
                  }
                  Image(systemName: "plus")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(MacTheme.accentForeground)
                    .frame(width: 20, height: 20)
                    .background(MacTheme.accent, in: Circle())
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
                Text("Adds a color-grading layer above your clips. Drag its edges to span multiple clips and tune Temperature, Exposure, Contrast & more in the right Inspector.")
                  .font(.system(size: 10))
                  .foregroundStyle(MacTheme.textMuted)
                  .multilineTextAlignment(.leading)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            .buttonStyle(.plain)
            .disabled(model.laneShape.noPieces)
            .opacity(model.laneShape.noPieces ? 0.45 : 1)
            .accessibilityIdentifier("mac.adjustment.addCustom")
            .draggable("va-adjust:custom")
          }

          if !savedPresets.list.isEmpty || adjustmentSection == "Presets" {
            HStack {
              sectionHeading("My Saved Presets")
              Spacer()
              if !savedPresets.list.isEmpty {
                Text("\(savedPresets.list.count)")
                  .font(.system(size: 10).monospacedDigit())
                  .foregroundStyle(MacTheme.textMuted)
              }
            }

            if savedPresets.list.isEmpty {
              Text("Grade any clip or adjustment layer and click Save as Preset in the Inspector to reuse it here.")
                .font(.system(size: 10.5))
                .foregroundStyle(MacTheme.textMuted)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 6))
            } else {
              LazyVGrid(columns: [GridItem(.adaptive(minimum: 94, maximum: 140), spacing: 10)], spacing: 10) {
                ForEach(savedPresets.list) { preset in
                  let trying = model.isTrying("adjust:saved:\(preset.id)")
                  MacLookTile(id: "adjust.saved.\(preset.id)", title: preset.name, active: false, trying: trying, thumbHeight: 58,
                              tryIt: { model.tryAdjustment("saved:\(preset.id)") { TimelineEditorModel.applyPreset(preset, to: &$0) } }) {
                    model.endLookTrial()
                    addSavedAdjustmentPreset(preset)
                  } card: {
                    VStack(spacing: 4) {
                      ZStack(alignment: .bottomTrailing) {
                        RoundedRectangle(cornerRadius: 6)
                          .fill(LinearGradient(colors: [MacTheme.accent.opacity(0.32), MacTheme.windowBg], startPoint: .topLeading, endPoint: .bottomTrailing))
                          .frame(height: 58)
                          .overlay {
                            VStack(spacing: 3) {
                              Image(systemName: "swatchpalette.fill")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(MacTheme.accentText)
                              Text("\(preset.values.count + preset.maps.count) settings")
                                .font(.system(size: 8.5))
                                .foregroundStyle(MacTheme.textMuted)
                            }
                          }
                          .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(trying ? MacTheme.accent : MacTheme.accent.opacity(0.35), lineWidth: trying ? 2 : 1))
                      }
                      Text(preset.name)
                        .font(.system(size: 10.5, weight: trying ? .semibold : .medium))
                        .foregroundStyle(trying ? MacTheme.accentText : MacTheme.textPrimary)
                        .lineLimit(1)
                    }
                  }
                  .disabled(model.laneShape.noPieces)
                  .opacity(model.laneShape.noPieces ? 0.45 : 1)
                  .draggable("va-adjust:preset:\(preset.id)")
                  .contextMenu {
                    Button("Add as Adjustment Layer") { addSavedAdjustmentPreset(preset) }
                    if model.selected != nil {
                      Button("Apply to Selected Clip") {
                        model.applyAdjustPreset(preset.values, maps: preset.maps)
                      }
                    }
                    Divider()
                    Button("Rename…") {
                      renamePresetDraft = preset.name
                      renamingPreset = preset
                    }
                    Button("Delete", role: .destructive) {
                      savedPresets.remove(preset.id)
                    }
                  }
                }
              }
            }
          }

          sectionHeading("Quick Grade Layers")
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 94, maximum: 140), spacing: 10)], spacing: 10) {
            ForEach(Self.adjustmentPresets) { preset in
              let trying = model.isTrying("adjust:quick:\(preset.id)")
              MacLookTile(id: "adjust.\(preset.id)", title: preset.title, active: false, trying: trying, thumbHeight: 62,
                          tryIt: { model.tryAdjustment("quick:\(preset.id)", preset.apply) }) {
                model.endLookTrial()
                addAdjustmentLayer(name: preset.title, configure: preset.apply)
              } card: {
                VStack(spacing: 4) {
                  ZStack(alignment: .bottomTrailing) {
                    RoundedRectangle(cornerRadius: 6)
                      .fill(LinearGradient(colors: [preset.tint.opacity(0.36), MacTheme.windowBg], startPoint: .topLeading, endPoint: .bottomTrailing))
                      .frame(height: 62)
                      .overlay {
                        VStack(spacing: 3) {
                          Image(systemName: preset.icon)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(preset.tint)
                          Text(preset.subtitle)
                            .font(.system(size: 8.5))
                            .foregroundStyle(MacTheme.textMuted)
                            .lineLimit(1)
                            .padding(.horizontal, 4)
                        }
                      }
                      .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(trying ? MacTheme.accent : Color.white.opacity(0.08), lineWidth: trying ? 2 : 1))
                  }
                  Text(preset.title)
                    .font(.system(size: 10.5, weight: trying ? .semibold : .medium))
                    .foregroundStyle(trying ? MacTheme.accentText : MacTheme.textSecondary)
                    .lineLimit(1)
                }
              }
              .disabled(model.laneShape.noPieces)
              .opacity(model.laneShape.noPieces ? 0.45 : 1)
              .draggable("va-adjust:quick:\(preset.id)")
            }
          }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
      }
    }
      .padding(.top, 8)
      .alert("Rename Preset", isPresented: Binding(get: { renamingPreset != nil }, set: { if !$0 { renamingPreset = nil } })) {
        TextField("Preset name", text: $renamePresetDraft)
        Button("Cancel", role: .cancel) { renamingPreset = nil }
        Button("Save") {
          if let p = renamingPreset { savedPresets.rename(p.id, to: renamePresetDraft) }
          renamingPreset = nil
        }
      }
  }

  // MARK: - Shared rows

  private func sectionHeading(_ title: String) -> some View {
    Text(title)
      .font(.system(size: 11, weight: .semibold))
      .foregroundStyle(MacTheme.textSecondary)
  }

  private func searchField(_ placeholder: String) -> some View {
    searchFieldInline(placeholder)
      .padding(.horizontal, 10)
  }

  private func searchFieldInline(_ placeholder: String) -> some View {
    HStack(spacing: 6) {
      Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(MacTheme.textMuted)
      TextField(placeholder, text: $search)
        .textFieldStyle(.plain)
        .font(.system(size: 11))
        .foregroundStyle(MacTheme.textPrimary)
      if !search.isEmpty {
        Button { search = "" } label: {
          Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(MacTheme.textMuted)
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.horizontal, 8)
    .frame(height: 26)
    .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 5))
  }

  private func browserActionRow(_ title: String, subtitle: String, icon: String, accent: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 10) {
        Image(systemName: icon)
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(accent ? MacTheme.accentForeground : MacTheme.accentText)
          .frame(width: 30, height: 30)
          .background(accent ? MacTheme.accent : MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 6))
        VStack(alignment: .leading, spacing: 1.5) {
          Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(MacTheme.textPrimary)
          Text(subtitle).font(.system(size: 10)).foregroundStyle(MacTheme.textMuted).lineLimit(2)
        }
        Spacer(minLength: 0)
        Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(MacTheme.textMuted)
      }
      .padding(.horizontal, 8).padding(.vertical, 7)
      .background(MacTheme.headerBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 6))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

/// A browser preview card: renders a live CoreImage `filterThumb` or gradient fallback.
private struct MacPreviewCard: View {
  let title: String
  let icon: String
  let tint: Color
  let active: Bool
  let previewID: String?
  let thumb: UIImage?
  var trying = false

  @State private var hovering = false
  @State private var hostPoster: UIImage?

  var body: some View {
    let poster: UIImage? = thumb ?? hostPoster

    return VStack(spacing: 4) {
      ZStack(alignment: .bottomTrailing) {
        ZStack {
          if let poster {
            Image(uiImage: poster)
              .resizable()
              .scaledToFill()
              .accessibilityHidden(true)
          } else {
            LinearGradient(
              colors: [tint.opacity(active ? 0.42 : 0.26), MacTheme.windowBg],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            )
            Image(systemName: icon)
              .font(.system(size: 18, weight: .medium))
              .foregroundStyle(active ? MacTheme.accentText : MacTheme.textPrimary.opacity(0.88))
          }
        }
        .frame(height: 76)
        .frame(maxWidth: .infinity)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 6))
        // (a poster filled to the tile reaches past it, unseen: clicks there would land on this tile from the row
        // above or below, outside its button, and do nothing)
        .contentShape(Rectangle())
        .overlay(
          RoundedRectangle(cornerRadius: 6)
            .strokeBorder(active || trying ? MacTheme.accent : (hovering ? Color.white.opacity(0.28) : Color.white.opacity(0.06)),
                          lineWidth: trying ? 2 : (active ? 1.75 : 1))
        )
        .overlay(alignment: .topLeading) {
          if trying {
            Image(systemName: "play.fill")
              .font(.system(size: 7.5, weight: .bold))
              .foregroundStyle(MacTheme.accentForeground)
              .frame(width: 16, height: 16)
              .background(MacTheme.accent, in: Circle())
              .padding(4)
              .accessibilityHidden(true)
          }
        }
        // (its + is MacLookTile's, a button of its own over this corner)
      }

      Text(title)
        .font(.system(size: 10.5, weight: active || trying ? .semibold : .regular))
        .foregroundStyle(active || trying ? MacTheme.accentText : MacTheme.textSecondary)
        .lineLimit(1)
        .frame(maxWidth: .infinity)
    }
    .onHover { hovering = $0 }
    .task(id: previewID) {
      guard thumb == nil, let pid = previewID else { return }
      let kind: EditorAssetKind = pid.hasPrefix("transition-") ? .transition : .effect
      let lookup = pid.hasPrefix("transition-") ? String(pid.dropFirst("transition-".count)) : pid
      if let url = EditorHostRuntime.shared.previewThumbnailURL(kind: kind, id: lookup) {
        hostPoster = await AsyncImageThumbCache.load(url: url)
      }
    }
  }
}

/// A browser tile whose click tries its look on the video in the player and whose + adds it: the card is one
/// button, the + a second one over the thumbnail's corner. `thumbHeight`: how far
/// down the card the thumbnail ends (nil: the card is all thumbnail, the + in its own corner). A drag adds it too (the
/// card's `.draggable`, where it's used).
private struct MacLookTile<Card: View>: View {
  let id: String
  let title: String
  let active: Bool
  let trying: Bool
  var thumbHeight: CGFloat? = 76
  let tryIt: () -> Void
  let add: () -> Void
  @ViewBuilder let card: () -> Card

  var body: some View {
    Button(action: tryIt) { card() }
      .buttonStyle(.plain)
      .accessibilityIdentifier("mac.try.\(id)")
      .accessibilityLabel(title)
      .accessibilityValue(trying ? "Previewing" : "")
      .accessibilityHint("Plays it on your video. Click again to stop.")
      .help("Click to preview \(title) on your video")
      .overlay(alignment: thumbHeight == nil ? .bottomTrailing : .topTrailing) { addButton }
  }

  /// The + on its corner. (Apart from the card, its colours and paddings worked out first: in one expression Xcode 27.3's
  /// compiler gives up on it.)
  private var addButton: some View {
    let hit: CGFloat = 24, dot: CGFloat = 18
    let ink: Color = active || trying ? MacTheme.accentForeground : .white
    let fill: Color = active || trying ? MacTheme.accent : Color.black.opacity(0.6)
    let top: CGFloat = thumbHeight.map { max(0, $0 - hit - 4) } ?? 0
    let edges: Edge.Set = thumbHeight == nil ? [.trailing, .bottom] : [.trailing]
    return Button(action: add) {
      Image(systemName: active ? "checkmark" : "plus")
        .font(.system(size: 8.5, weight: .bold))
        .foregroundStyle(ink)
        .frame(width: dot, height: dot)
        .background(fill, in: Circle())
        .overlay(Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75))
        .frame(width: hit, height: hit, alignment: .bottomTrailing)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("mac.add.\(id)")
    .accessibilityLabel("Add \(title)")
    .help("Add \(title)")
    .padding(.top, top)
    .padding(edges, 4)
  }
}

private struct MacAudioWaveformArt: View {
  let peaks: AudioPeaks?
  let duration: Double

  var body: some View {
    ZStack {
      Color(red: 0.055, green: 0.195, blue: 0.305)
      if let peaks, duration > 0.05 {
        Canvas { ctx, size in
          let barW: CGFloat = 2
          let gap: CGFloat = 1
          let stride = barW + gap
          let count = max(1, Int(size.width / stride))
          let seg = duration / Double(count)
          for idx in 0..<count {
            let a = Double(idx) * seg
            let lv = CGFloat(min(1, max(0.05, peaks.level(from: a, to: a + seg))))
            let h = max(3, lv * (size.height - 4))
            let x = CGFloat(idx) * stride
            let y = size.height - h
            let rect = CGRect(x: x, y: y, width: barW, height: h)
            ctx.fill(Path(rect), with: .color(Color(red: 0.16, green: 0.54, blue: 0.78)))
            if lv >= 0.78 {
              let tipH = min(h, max(3, (lv - 0.72) * size.height))
              ctx.fill(Path(CGRect(x: x, y: y, width: barW, height: tipH)),
                       with: .color(Color(red: 0.96, green: 0.54, blue: 0.16)))
            }
          }
        }
      } else {
        Image(systemName: "waveform")
          .font(.system(size: 18))
          .foregroundStyle(MacTheme.accentText.opacity(0.85))
      }
    }
  }
}

/// Interactive cyan In/Out sub-clip range overlay with draggable left/right white bracket handles,
/// live cyan timestamp pill below the active handle, dimmed excluded regions, reset `×`, and `+` add button.
private struct MacSourceTrimRangeOverlay: View {
  let duration: Double
  let width: CGFloat
  let height: CGFloat
  @Binding var range: ClosedRange<Double>?
  let onScrub: (Double) -> Void
  let onAddRange: (ClosedRange<Double>?) -> Void

  @State private var dragSide: Side? = nil
  @State private var dragStartRange: ClosedRange<Double>? = nil

  private enum Side { case leading, trailing }

  private var effectiveRange: ClosedRange<Double> {
    guard duration > 0.04 else { return 0...0 }
    if let r = range {
      let minSpan = min(0.03, duration * 0.25)
      let lo = max(0, min(duration - minSpan, r.lowerBound))
      let hi = max(lo + minSpan, min(duration, r.upperBound))
      return lo...hi
    }
    return 0...duration
  }

  private var isTrimmed: Bool {
    guard let r = range else { return false }
    return TimelineEditor.isMeaningfulSourceTrim(r, duration: duration)
  }

  private func dragTimestamp(_ t: Double) -> String {
    TimelineEditor.centisecondClock(t)
  }

  var body: some View {
    if duration > 0.2, width > 20 {
      let r = effectiveRange
      let loX = CGFloat(r.lowerBound / duration) * width
      let hiX = CGFloat(r.upperBound / duration) * width
      let boxW = max(12, hiX - loX)

      ZStack(alignment: .topLeading) {
        // Dim excluded footage left & right of selected In–Out range
        if loX > 1 {
          Rectangle()
            .fill(Color.black.opacity(0.56))
            .frame(width: loX, height: height)
            .allowsHitTesting(false)
        }
        if width - hiX > 1 {
          Rectangle()
            .fill(Color.black.opacity(0.56))
            .frame(width: max(0, width - hiX), height: height)
            .offset(x: hiX)
            .allowsHitTesting(false)
        }

        // Cyan selection border around active In–Out sub-clip
        RoundedRectangle(cornerRadius: 4)
          .strokeBorder(MacTheme.accent, lineWidth: 1.75)
          .frame(width: boxW, height: height)
          .offset(x: loX)
          .allowsHitTesting(false)

        // Left white vertical trim tab
        rangeHandle(side: .leading, x: loX)
        // Right white vertical trim tab
        rangeHandle(side: .trailing, x: hiX)

        // Small × clear-range badge when trimmed
        if isTrimmed {
          let clearSz: CGFloat = 14
          Button {
            range = nil
            onScrub(0)
          } label: {
            Image(systemName: "xmark")
              .font(.system(size: 7.5, weight: .bold))
              .foregroundStyle(.white)
              .frame(width: clearSz, height: clearSz)
              .background(Color.black.opacity(0.80), in: RoundedRectangle(cornerRadius: 3))
          }
          .buttonStyle(.plain)
          .offset(x: max(2, loX - clearSz - 2), y: 2)
          .help("Clear In/Out Selection")
        }

        // Accent + button anchored to bottom-right of selected range
        let addSz: CGFloat = 18
        Button {
          onAddRange(isTrimmed ? r : nil)
        } label: {
          Image(systemName: "plus")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(MacTheme.accentForeground)
            .frame(width: addSz, height: addSz)
            .background(MacTheme.accent, in: Circle())
            .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
        }
        .buttonStyle(.plain)
        .offset(x: max(2, min(width - addSz - 2, hiX - addSz - 2)), y: max(2, height - addSz - 2))
        .help(isTrimmed ? "Add Selected Range to Timeline" : "Add to Timeline")

        // Live timestamp directly below the actively dragged handle
        if let side = dragSide {
          let activeT = side == .leading ? r.lowerBound : r.upperBound
          let anchorX = side == .leading ? loX : hiX
          Text(dragTimestamp(activeT))
            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(MacTheme.accentText)
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(MacTheme.windowBg.opacity(0.95), in: RoundedRectangle(cornerRadius: 3))
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(MacTheme.accent.opacity(0.6), lineWidth: 0.8))
            .fixedSize()
            .position(x: min(max(28, anchorX), max(28, width - 28)), y: height + 10)
            .allowsHitTesting(false)
        }
      }
      .frame(width: width, height: height, alignment: .topLeading)
    }
  }

  private func rangeHandle(side: Side, x: CGFloat) -> some View {
    let isLeading = side == .leading
    let hitW: CGFloat = 12
    return ZStack {
      Color.clear.frame(width: hitW, height: height).contentShape(Rectangle())
      RoundedRectangle(cornerRadius: 2)
        .fill(.white)
        .frame(width: 4, height: min(20, max(12, height * 0.36)))
        .shadow(color: .black.opacity(0.45), radius: 1.5)
    }
    .frame(width: hitW, height: height)
    .offset(x: x - hitW / 2, y: 0)
    .macCursor(.trimEdge)
    .help(isLeading ? "Drag to set In point" : "Drag to set Out point")
    .highPriorityGesture(
      DragGesture(minimumDistance: 1)
        .onChanged { g in
          if dragSide == nil {
            dragSide = side
            dragStartRange = effectiveRange
          }
          guard let base = dragStartRange, width > 1 else { return }
          let dt = Double(g.translation.width / width) * duration
          let minSpan = min(0.05, duration * 0.1)
          if isLeading {
            let nextLo = max(0, min(base.upperBound - minSpan, base.lowerBound + dt))
            range = nextLo...base.upperBound
            onScrub(nextLo)
          } else {
            let nextHi = min(duration, max(base.lowerBound + minSpan, base.upperBound + dt))
            range = base.lowerBound...nextHi
            onScrub(nextHi)
          }
        }
        .onEnded { _ in
          dragSide = nil
          dragStartRange = nil
        }
    )
  }
}

/// The Media Bin card's top-right badge when the pointer isn't skimming it.
enum MacMediaBin {
  /// A clip's length rounded up to whole seconds (a 1.17 s clip reads 00:02); IMG for a photo; AUD or VID while the
  /// length isn't known yet.
  @MainActor static func lengthBadge(duration: Double?, isPhoto: Bool, isAudio: Bool) -> String {
    isPhoto ? "IMG" : duration.map { TimelineEditor.totalClock($0) } ?? (isAudio ? "AUD" : "VID")
  }
}

/// The Media Bin's folders.
enum MacMediaFolders {
  /// Every folder to show, in name order: the ones clips are tagged with (clips still in the project only) and the
  /// ones kept without clips. A name in both is one folder.
  static func names(assigned: [String: String], validIDs: Set<String>, empty: [String]) -> [String] {
    var names = Set(assigned.filter { validIDs.contains($0.key) }.values)
    names.formUnion(empty.filter { !$0.isEmpty })
    return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
  }

  /// The folder that stays open: the current one while it still exists, else none (back to All).
  static func openFolder(_ current: String?, existing: [String]) -> String? {
    current.flatMap { existing.contains($0) ? $0 : nil }
  }

  /// Clip IDs to move when drag `payloads` (`"va-clip:<id>"` or `"va-clip:<id>:<in>:<out>"`) land on a folder or `All`.
  /// Dragging a clip that is part of `selected` moves every valid selected clip; dragging an unselected clip moves only
  /// the dragged clip(s). Ignores non-clip payloads and unknown IDs, preserving order without duplicates.
  static func dropClipIDs(payloads: [String], selected: Set<String>, validIDs: Set<String>) -> [String] {
    var result: [String] = []
    var seen = Set<String>()
    func append(_ id: String) {
      if validIDs.contains(id), seen.insert(id).inserted { result.append(id) }
    }
    for payload in payloads {
      let parsedList = TimelineEditor.parseClipDropPayloads(payload)
      guard !parsedList.isEmpty else { continue }
      for parsed in parsedList {
        guard validIDs.contains(parsed.id) else { continue }
        if selected.contains(parsed.id) {
          for id in selected.sorted() { append(id) }
        } else {
          append(parsed.id)
        }
      }
    }
    return result
  }
}

/// Which Media Bin clips are selected after a Command-click.
enum MacMediaSelection {
  /// Toggles `clicked`. The first Command-click also takes in the clip pinned by the plain click before it (the one
  /// drawn as selected), so click then Command-click selects both, as in a file dialog; a pinned clip that isn't in
  /// the list on screen is left out.
  static func commandClick(current: Set<String>, clicked: String, pinnedID: String?, visibleIDs: [String]) -> Set<String> {
    var next = current
    if current.isEmpty, let pinnedID, pinnedID != clicked, visibleIDs.contains(pinnedID) {
      next.insert(pinnedID)
    }
    if next.contains(clicked) { next.remove(clicked) } else { next.insert(clicked) }
    return next
  }
}

/// What a plain click on a Media Bin clip does. A click never closes the preview: on a new clip it pins it, inside the
/// pinned clip's thumbnail it moves that clip's playhead there, and anywhere else on the pinned clip it changes nothing.
enum MacMediaBinTap: Equatable {
  case pin(start: Double)
  case seek(Double)
  case keep

  static func plain(
    clipID: String, isPhoto: Bool, pinnedID: String?, fraction: CGFloat?, duration: Double?, inPoint: Double?
  ) -> MacMediaBinTap {
    guard pinnedID == clipID else { return .pin(start: inPoint ?? 0) }
    guard !isPhoto, let fraction, let duration, duration > 0.04 else { return .keep }
    let target = Double(fraction) * duration
    return .seek(MacSourcePreviewPool.quantizeCentisecond(target, duration: duration))
  }
}

/// Media Browser Grid card with smooth pointer hover-scrubbing, real audio waveforms, `Added` badge,
/// and interactive source In/Out trim brackets when selected.
private struct MacMediaHoverCard: View {
  let clip: ImportedClip
  var sourcePreviewPool: MacSourcePreviewPool = .shared
  let poster: UIImage?
  let duration: Double?
  let filmstrip: Filmstrip
  let peaks: AudioPeaks?
  let previewing: Bool
  /// Where the pinned clip was last put, for its playhead line while the shared player is on another clip.
  var pinnedTime: Double? = nil
  let isAdded: Bool
  var usedSpans: [ClosedRange<Double>] = []
  @Binding var trimRange: ClosedRange<Double>?
  let onScrubSource: (Double) -> Void
  var onHoverScrub: (Double?) -> Void = { _ in }
  /// A plain click; the value is how far across the thumbnail it landed (nil when it was on the name).
  let onPreview: (CGFloat?) -> Void
  let onAddMain: (ClosedRange<Double>?) -> Void
  let onAddOverlay: (ClosedRange<Double>?) -> Void
  let onReplaceSelected: (() -> Void)?
  var customDragPayload: String? = nil
  let folders: [String]
  let inFolder: Bool
  let onNewFolder: () -> Void
  let onMoveToFolder: (String) -> Void
  let onRemoveFromFolder: () -> Void
  let onGetInfo: () -> Void
  let onRevealInFolder: (() -> Void)?
  let onRemoveFromProject: () -> Void

  @State private var hoverFrac: CGFloat?
  private final class MeasuredWidth {
    var value: CGFloat = 110
  }
  @State private var measured = MeasuredWidth()
  @State private var cardWidth: CGFloat = 110
  @State private var cachedSkimFrame: UIImage?
  @State private var lastTapTime: Date?

  private var isPhoto: Bool { clip.kind == .photo }
  private var isAudio: Bool { clip.kind == .audio }
  private var isVideo: Bool { clip.kind == .video }

  private var skimTime: Double? {
    guard isVideo, let frac = hoverFrac, let dur = duration, dur > 0.04 else { return nil }
    return MacSourcePreviewPool.quantizeCentisecond(Double(frac) * dur, duration: dur)
  }

  private var liveFilmstripFrame: UIImage? {
    guard let t = skimTime else { return nil }
    return filmstrip.frame(clip.id, at: t)
  }

  private var shownImage: UIImage? {
    if hoverFrac != nil, let frame = liveFilmstripFrame ?? cachedSkimFrame {
      return frame
    }
    return poster
  }

  private var showsLiveHoverPlayer: Bool {
    isVideo && hoverFrac != nil && sourcePreviewPool.activeClipID == clip.id
  }

  private var dragPayload: String {
    if let customDragPayload { return customDragPayload }
    if let r = trimRange, let dur = duration, TimelineEditor.isMeaningfulSourceTrim(r, duration: dur) {
      return String(format: "va-clip:%@:%.3f:%.3f", clip.id, r.lowerBound, r.upperBound)
    }
    return "va-clip:\(clip.id)"
  }

  var body: some View {
    VStack(spacing: 4) {
      ZStack {
        Group {
          if isAudio {
            MacAudioWaveformArt(peaks: peaks, duration: duration ?? 0)
          } else if showsLiveHoverPlayer {
            ZStack {
              if let img = shownImage {
                Image(uiImage: img).resizable().scaledToFill()
              }
              PlayerLayerView(player: sourcePreviewPool.player, videoGravity: .resizeAspectFill)
                .allowsHitTesting(false)
            }
          } else if let img = shownImage {
            Image(uiImage: img).resizable().scaledToFill()
          } else {
            Rectangle().fill(MacTheme.windowBg)
              .overlay {
                Image(systemName: isPhoto ? "photo" : "film")
                  .font(.system(size: 18)).foregroundStyle(MacTheme.textMuted)
              }
          }
        }
        .frame(height: 68)
        .frame(maxWidth: .infinity)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 6))

        // Hover-scrub vertical white hairline on video cards (scrubs thumbnail + center Source Player)
        if isVideo, let frac = hoverFrac {
          Rectangle()
            .fill(.white.opacity(0.92))
            .frame(width: 1.25, height: 68)
            .frame(maxWidth: .infinity, alignment: .leading)
            .offset(x: max(1, min(cardWidth - 2, frac * cardWidth)))
            .allowsHitTesting(false)
        }

        // The pinned clip's own playhead line: it stays where a click or playback left it, wherever the pointer is.
        if previewing, !isPhoto, let dur = duration, dur > 0.04 {
          let pool = sourcePreviewPool
          let _ = pool.seekRevision
          let liveTick = pool.isPlaying && pool.activeClipID == clip.id
          TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: !liveTick)) { _ in
            let t: Double = pool.displayTime(for: clip.id, fallback: pinnedTime ?? 0)
            let frac = CGFloat(max(0, min(1, t / dur)))
            Rectangle()
              .fill(.white.opacity(0.92))
              .frame(width: 1.25, height: 68)
              .frame(maxWidth: .infinity, alignment: .leading)
              .offset(x: max(1, min(cardWidth - 2, frac * cardWidth)))
          }
          .allowsHitTesting(false)
        }

        // Top-left `Added` & external-link badges
        if isAdded || clip.isLinked {
          HStack(spacing: 3) {
            if isAdded {
              Text("Added")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 4.5).padding(.vertical, 1.5)
                .background(Color.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 3))
            }
            if clip.isLinked {
              Image(systemName: "link")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(MacTheme.accentText)
                .padding(3)
                .background(Color.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 3))
                .help("Referenced in place on disk (not duplicated into project)")
            }
          }
          .padding(4)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
          .allowsHitTesting(false)
        }

        // Top-right live 0.01s skim timecode or clip duration badge
        Text(skimTime.map { TimelineEditor.centisecondClock($0) }
             ?? MacMediaBin.lengthBadge(duration: duration, isPhoto: isPhoto, isAudio: isAudio))
          .font(.system(size: 9, weight: .medium).monospacedDigit())
          .foregroundStyle(skimTime != nil ? MacTheme.accentForeground : .white)
          .padding(.horizontal, 4).padding(.vertical, 1.5)
          .background((skimTime != nil ? MacTheme.accent : Color.black.opacity(0.65)), in: RoundedRectangle(cornerRadius: 3))
          .padding(4)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
          .allowsHitTesting(false)

        if !usedSpans.isEmpty {
          VStack {
            Spacer()
            ZStack(alignment: .leading) {
              Rectangle().fill(Color.black.opacity(0.45)).frame(height: 3.5)
              ForEach(Array(usedSpans.enumerated()), id: \.offset) { _, span in
                let lo = CGFloat(span.lowerBound)
                let hi = CGFloat(span.upperBound)
                Rectangle()
                  .fill(MacTheme.accent)
                  .frame(width: max(3, (hi - lo) * cardWidth), height: 3.5)
                  .offset(x: lo * cardWidth)
              }
            }
          }
          .frame(height: 68)
          .allowsHitTesting(false)
        }

        // Non-crowded In/Out range indicator on compact Grid cards (full draggable handles live in Center Source Preview & List View)
        if let r = trimRange, let dur = duration, dur > 0.2, TimelineEditor.isMeaningfulSourceTrim(r, duration: dur) {
          let loFrac = CGFloat(max(0, min(1, r.lowerBound / dur)))
          let hiFrac = CGFloat(max(loFrac, min(1, r.upperBound / dur)))
          VStack {
            Spacer()
            ZStack(alignment: .leading) {
              Rectangle().fill(Color.black.opacity(0.45)).frame(height: 4)
              Rectangle()
                .fill(Color.white)
                .frame(width: max(4, (hiFrac - loFrac) * cardWidth), height: 4)
                .offset(x: loFrac * cardWidth)
            }
          }
          .frame(height: 68)
          .allowsHitTesting(false)
        }
        addMainButton
      }
      .overlay(
        RoundedRectangle(cornerRadius: 6)
          .strokeBorder(previewing ? MacTheme.accent : (hoverFrac != nil ? Color.white.opacity(0.35) : Color.white.opacity(0.06)),
                        lineWidth: previewing ? 1.75 : 1)
          .allowsHitTesting(false)
      )
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
        let clamped = max(1, w)
        measured.value = clamped
        if (hoverFrac != nil || previewing) && abs(cardWidth - clamped) > 0.5 {
          cardWidth = clamped
        }
      }
      .onContinuousHover(coordinateSpace: .local) { phase in
        guard isVideo else { return }
        switch phase {
        case .active(let pt):
          // Hovering the pinned card moves nothing: its line is the playhead, set by a click.
          if previewing {
            if hoverFrac != nil {
              hoverFrac = nil
              cachedSkimFrame = nil
            }
            return
          }
          let cw = max(1, measured.value)
          if abs(cardWidth - cw) > 0.5 { cardWidth = cw }
          let f = min(1, max(0, pt.x / cw))
          hoverFrac = f
          if let dur = duration, dur > 0.04 {
            let t = MacSourcePreviewPool.quantizeCentisecond(Double(f) * dur, duration: dur)
            onHoverScrub(t)
          }
        case .ended:
          hoverFrac = nil
          cachedSkimFrame = nil
          onHoverScrub(nil)
        }
      }
      .onChange(of: liveFilmstripFrame) { _, next in
        if let next, hoverFrac != nil {
          cachedSkimFrame = next
        }
      }
      .onChange(of: previewing) { _, pinned in
        // The click that pins the card ends its hover skim at once, not at the next pointer move.
        if pinned {
          if abs(cardWidth - measured.value) > 0.5 { cardWidth = max(1, measured.value) }
          hoverFrac = nil
          cachedSkimFrame = nil
        }
      }
      .onDisappear {
        if hoverFrac != nil {
          hoverFrac = nil
          cachedSkimFrame = nil
          onHoverScrub(nil)
        }
      }

      Text(clip.file.lastPathComponent)
        .font(.system(size: 10))
        .foregroundStyle(MacTheme.textSecondary)
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: .infinity)
        .help(clip.file.lastPathComponent)
    }
    .contentShape(Rectangle())
    .draggable(dragPayload)
    .onTapGesture(coordinateSpace: .local) { loc in
      let now = Date()
      if let prev = lastTapTime, let dt = Optional(now.timeIntervalSince(prev)), dt >= 0 && dt < 0.30 {
        lastTapTime = nil
        onAddMain(trimRange)
      } else {
        lastTapTime = now
        let frac: CGFloat? = loc.y <= 68 ? min(1, max(0, loc.x / max(1, measured.value))) : nil
        onPreview(frac)
      }
    }
    .contextMenu {
      Button(isAudio ? "Add to Audio Track" : "Add to Main Track") { onAddMain(trimRange) }
      if !isAudio {
        Button("Add as Overlay") { onAddOverlay(trimRange) }
        if let onReplaceSelected {
          Divider()
          Button("Replace Selected Clip", action: onReplaceSelected)
        }
      }
      Divider()
      Button("New Folder with Selected Item(s)", action: onNewFolder)
      if !folders.isEmpty {
        Menu("Move to Folder") {
          ForEach(folders, id: \.self) { name in
            Button(name) { onMoveToFolder(name) }
          }
        }
      }
      if inFolder {
        Button("Remove from Folder", action: onRemoveFromFolder)
      }
      Divider()
      Button("Get Info", action: onGetInfo)
      if let onRevealInFolder {
        Button("Open in Folder", action: onRevealInFolder)
      }
      Divider()
      Button("Remove from Project", role: .destructive, action: onRemoveFromProject)
    }
  }

  private var addMainButton: some View {
    Button { onAddMain(trimRange) } label: {
      Image(systemName: "plus")
        .font(.system(size: 9.5, weight: .bold))
        .foregroundStyle(MacTheme.accentForeground)
        .frame(width: 20, height: 20)
        .background(MacTheme.accent, in: Circle())
        .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
    }
    .buttonStyle(.plain)
    .padding(4)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    .accessibilityLabel("Add \(clip.file.lastPathComponent)")
    .accessibilityIdentifier("mac.media.add.\(clip.id)")
    .help(isAudio ? "Add to Audio Track" : "Add to Timeline")
  }
}

/// List View Media Bin row: a filmstrip (or waveform) with the full untruncated filename below, `Added` badge, and live
/// sliding cyan In/Out sub-clip brackets.
private struct MacMediaListRow: View {
  let clip: ImportedClip
  var sourcePreviewPool: MacSourcePreviewPool = .shared
  let poster: UIImage?
  let duration: Double?
  let filmstrip: Filmstrip
  let peaks: AudioPeaks?
  let previewing: Bool
  /// Where the pinned clip was last put, for its playhead line while the shared player is on another clip.
  var pinnedTime: Double? = nil
  let isAdded: Bool
  let isPicked: Bool
  @Binding var trimRange: ClosedRange<Double>?
  let onScrubSource: (Double) -> Void
  var onHoverScrub: (Double?) -> Void = { _ in }
  /// A plain click; the value is how far across the thumbnail it landed (nil when it was on the name).
  let onPreview: (CGFloat?) -> Void
  let onAddMain: (ClosedRange<Double>?) -> Void
  let onAddOverlay: (ClosedRange<Double>?) -> Void
  let onReplaceSelected: (() -> Void)?
  var customDragPayload: String? = nil
  let folders: [String]
  let inFolder: Bool
  let onNewFolder: () -> Void
  let onMoveToFolder: (String) -> Void
  let onRemoveFromFolder: () -> Void
  let onGetInfo: () -> Void
  let onRevealInFolder: (() -> Void)?
  let onRemoveFromProject: () -> Void

  private final class MeasuredRowWidth {
    var value: CGFloat = 240
  }
  @State private var measuredRow = MeasuredRowWidth()
  @State private var rowWidth: CGFloat = 240
  @State private var hoverFrac: CGFloat? = nil
  @State private var lastTapTime: Date? = nil

  private var isPhoto: Bool { clip.kind == .photo }
  private var isAudio: Bool { clip.kind == .audio }
  private var isVideo: Bool { clip.kind == .video }
  private let stripH: CGFloat = 42

  private var dragPayload: String {
    if let customDragPayload { return customDragPayload }
    if let r = trimRange, let dur = duration, TimelineEditor.isMeaningfulSourceTrim(r, duration: dur) {
      return String(format: "va-clip:%@:%.3f:%.3f", clip.id, r.lowerBound, r.upperBound)
    }
    return "va-clip:\(clip.id)"
  }

  var body: some View {
    let slotCount = max(4, min(10, Int(rowWidth / 34)))
    VStack(alignment: .leading, spacing: 3) {
      ZStack(alignment: .topLeading) {
        Group {
          if isAudio {
            MacAudioWaveformArt(peaks: peaks, duration: duration ?? 0)
          } else if isPhoto {
            if let poster {
              Image(uiImage: poster).resizable().scaledToFill()
            } else {
              Rectangle().fill(MacTheme.windowBg)
            }
          } else if let dur = duration, dur > 0.1 {
            HStack(spacing: 0) {
              ForEach(0..<slotCount, id: \.self) { idx in
                let t = (Double(idx) + 0.5) / Double(slotCount) * dur
                if let img = filmstrip.frame(clip.id, at: t) ?? poster {
                  Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: rowWidth / CGFloat(slotCount), height: stripH)
                    .clipped()
                } else {
                  Rectangle()
                    .fill(MacTheme.windowBg)
                    .frame(width: rowWidth / CGFloat(slotCount), height: stripH)
                }
              }
            }
          } else if let poster {
            Image(uiImage: poster).resizable().scaledToFill()
          } else {
            Rectangle().fill(MacTheme.windowBg)
          }
        }
        .frame(width: rowWidth, height: stripH)
        .clipShape(RoundedRectangle(cornerRadius: 4))

        // Vertical white hover-scrub hairline
        if isVideo, let frac = hoverFrac {
          Rectangle()
            .fill(.white.opacity(0.92))
            .frame(width: 1.25, height: stripH)
            .offset(x: max(1, min(rowWidth - 2, frac * rowWidth)))
            .allowsHitTesting(false)
        }

        // The pinned clip's own playhead line: it stays where a click or playback left it, wherever the pointer is.
        if previewing, !isPhoto, let dur = duration, dur > 0.04 {
          let pool = sourcePreviewPool
          let _ = pool.seekRevision
          let liveTick = pool.isPlaying && pool.activeClipID == clip.id
          TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: !liveTick)) { _ in
            let t: Double = pool.displayTime(for: clip.id, fallback: pinnedTime ?? 0)
            let frac = CGFloat(max(0, min(1, t / dur)))
            Rectangle()
              .fill(.white.opacity(0.92))
              .frame(width: 1.25, height: stripH)
              .offset(x: max(1, min(rowWidth - 2, frac * rowWidth)))
          }
          .allowsHitTesting(false)
        }

        if isAdded {
          Text("Added")
            .font(.system(size: 8.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 4.5).padding(.vertical, 1.5)
            .background(Color.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 3))
            .padding(3)
            .allowsHitTesting(false)
        }

        let hoverTimeText: String? = (isVideo && hoverFrac != nil && (duration ?? 0) > 0.04)
          ? TimelineEditor.centisecondClock(MacSourcePreviewPool.quantizeCentisecond(Double(hoverFrac!) * (duration ?? 0), duration: duration ?? 0))
          : nil
        Text(hoverTimeText ?? MacMediaBin.lengthBadge(duration: duration, isPhoto: isPhoto, isAudio: isAudio))
          .font(.system(size: 9, weight: .medium).monospacedDigit())
          .foregroundStyle(hoverTimeText != nil ? MacTheme.accentForeground : .white)
          .padding(.horizontal, 4).padding(.vertical, 1)
          .background((hoverTimeText != nil ? MacTheme.accent : Color.black.opacity(0.62)), in: RoundedRectangle(cornerRadius: 3))
          .padding(3)
          .frame(width: rowWidth, height: stripH, alignment: .topTrailing)
          .allowsHitTesting(false)

        if previewing && (isVideo || isAudio), let dur = duration, dur > 0.2 {
          MacSourceTrimRangeOverlay(
            duration: dur,
            width: rowWidth,
            height: stripH,
            range: $trimRange,
            onScrub: onScrubSource,
            onAddRange: onAddMain
          )
        } else if hoverFrac != nil || previewing {
          Button { onAddMain(trimRange) } label: {
            Image(systemName: "plus")
              .font(.system(size: 9, weight: .bold))
              .foregroundStyle(MacTheme.accentForeground)
              .frame(width: 18, height: 18)
              .background(MacTheme.accent, in: Circle())
              .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
          }
          .buttonStyle(.plain)
          .padding(3)
          .frame(width: rowWidth, height: stripH, alignment: .bottomTrailing)
        }
      }
      .frame(maxWidth: .infinity)
      .frame(height: stripH)
      .overlay(
        RoundedRectangle(cornerRadius: 4)
          .strokeBorder(isPicked ? MacTheme.accent : (previewing && !isVideo ? MacTheme.accent : Color.white.opacity(0.08)),
                        lineWidth: isPicked || (previewing && !isVideo) ? 1.75 : 1)
          .allowsHitTesting(false)
      )
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
        let next = max(40, w)
        measuredRow.value = next
        if !MacLiveResize.shared.isResizing || abs(rowWidth - next) >= 16 {
          if abs(rowWidth - next) > 0.5 { rowWidth = next }
        }
      }
      .onReceive(NotificationCenter.default.publisher(for: .macLiveResizeDidEnd)) { _ in
        let settled = max(40, measuredRow.value)
        if abs(rowWidth - settled) > 0.5 { rowWidth = settled }
      }
      .onContinuousHover(coordinateSpace: .local) { phase in
        switch phase {
        case .active(let pt):
          // Hovering the pinned row moves nothing: its line is the playhead, set by a click.
          if previewing {
            if hoverFrac != nil { hoverFrac = nil }
            return
          }
          let rw = max(1, measuredRow.value)
          if abs(rowWidth - rw) > 0.5 { rowWidth = rw }
          let f = min(1, max(0, pt.x / rw))
          hoverFrac = f
          if isVideo, let dur = duration, dur > 0.04 {
            let t = MacSourcePreviewPool.quantizeCentisecond(Double(f) * dur, duration: dur)
            onHoverScrub(t)
          }
        case .ended:
          hoverFrac = nil
          onHoverScrub(nil)
        }
      }
      .onChange(of: previewing) { _, pinned in
        // The click that pins the row ends its hover skim at once, not at the next pointer move.
        if pinned { hoverFrac = nil }
      }
      .onDisappear {
        if hoverFrac != nil {
          hoverFrac = nil
          onHoverScrub(nil)
        }
      }

      Text(clip.file.lastPathComponent)
        .font(.system(size: 10))
        .foregroundStyle(isPicked || previewing ? MacTheme.textPrimary : MacTheme.textSecondary)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.bottom, previewing && isVideo ? 8 : 0)
    .contentShape(Rectangle())
    .draggable(dragPayload)
    .onTapGesture(coordinateSpace: .local) { loc in
      let now = Date()
      if let prev = lastTapTime, let dt = Optional(now.timeIntervalSince(prev)), dt >= 0 && dt < 0.30 {
        lastTapTime = nil
        onAddMain(trimRange)
      } else {
        lastTapTime = now
        let frac: CGFloat? = loc.y <= stripH ? min(1, max(0, loc.x / max(1, measuredRow.value))) : nil
        onPreview(frac)
      }
    }
    .contextMenu {
      Button(isAudio ? "Add to Audio Track" : "Add to Main Track") { onAddMain(trimRange) }
      if !isAudio {
        Button("Add as Overlay") { onAddOverlay(trimRange) }
        if let onReplaceSelected {
          Divider()
          Button("Replace Selected Clip", action: onReplaceSelected)
        }
      }
      Divider()
      Button("New Folder with Selected Item(s)", action: onNewFolder)
      if !folders.isEmpty {
        Menu("Move to Folder") {
          ForEach(folders, id: \.self) { name in
            Button(name) { onMoveToFolder(name) }
          }
        }
      }
      if inFolder {
        Button("Remove from Folder", action: onRemoveFromFolder)
      }
      Divider()
      Button("Get Info", action: onGetInfo)
      if let onRevealInFolder {
        Button("Open in Folder", action: onRevealInFolder)
      }
      Divider()
      Button("Remove from Project", role: .destructive, action: onRemoveFromProject)
    }
  }
}

/// Compact adaptive Media Clip Get Info sheet.
private struct MacMediaClipInfoSheet: View {
  let clip: ImportedClip
  let duration: Double?
  let isUsedInTimeline: Bool
  let analysis: ClipAnalysis?
  let onRevealInFolder: () -> Void
  @Environment(\.dismiss) private var dismiss

  private var fileSizeText: String {
    if let values = try? clip.file.resourceValues(forKeys: [.fileSizeKey]), let sz = values.fileSize {
      return ByteCountFormatter.string(fromByteCount: Int64(sz), countStyle: .file)
    }
    return "Unknown"
  }

  private var kindLabel: String {
    switch clip.kind {
    case .video: "Video"
    case .photo: "Photo"
    case .audio: "Audio"
    }
  }

  private var resolutionText: String? {
    guard let m = analysis?.media, m.width > 0, m.height > 0 else { return nil }
    let fpsPart = m.fps > 0 ? String(format: " · %.2g fps", m.fps) : ""
    return "\(m.width) × \(m.height)\(fpsPart)"
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 10) {
        Image(systemName: clip.kind == .audio ? "waveform" : (clip.kind == .photo ? "photo" : "film"))
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(MacTheme.accentText)
        Text("Clip Info")
          .font(.system(size: 14, weight: .bold))
          .foregroundStyle(MacTheme.textPrimary)
        Spacer()
        Button("Done") { dismiss() }
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(MacTheme.accentText)
          .buttonStyle(.plain)
      }
      .padding(.horizontal, 16)
      .frame(height: 44)
      .background(MacTheme.headerBg)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      VStack(alignment: .leading, spacing: 10) {
        infoRow("Name", clip.file.lastPathComponent)
        infoRow("Kind", kindLabel)
        if let res = resolutionText { infoRow("Format", res) }
        if let duration, duration > 0 { infoRow("Duration", TimelineEditor.centisecondClock(duration)) }
        infoRow("Size", fileSizeText)
        infoRow("Timeline", isUsedInTimeline ? "Used in timeline" : "Not used in timeline")
        infoRow("File", clip.file.path)
      }
      .padding(16)

      Spacer(minLength: 0)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)
      HStack {
        Spacer()
        Button {
          onRevealInFolder()
        } label: {
          Label("Open in Folder", systemImage: "folder")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(MacTheme.accentForeground)
            .padding(.horizontal, 12).frame(height: 28)
            .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
      }
      .padding(12)
      .background(MacTheme.headerBg)
    }
    .background(MacTheme.windowBg)
  }

  private func infoRow(_ label: String, _ value: String) -> some View {
    HStack(alignment: .top, spacing: 12) {
      Text(label)
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(MacTheme.textMuted)
        .frame(width: 72, alignment: .trailing)
      Text(value)
        .font(.system(size: 11.5))
        .foregroundStyle(MacTheme.textPrimary)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

// MARK: - Inline Desktop Audio Browser (Sound FX & Tools)

private struct MacDesktopAudioBrowserView: View {
  let model: TimelineEditorModel
  @Binding var section: String
  let showSectionStrip: Bool
  let actions: MacBrowserActions

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if showSectionStrip {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 4) {
            Button { section = "Tools" } label: {
              Text("Tools")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(MacTheme.accentText)
                .padding(.horizontal, 8).padding(.vertical, 3.5)
                .background(MacTheme.toggleWell, in: RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
          }
          .padding(.horizontal, 10)
          .padding(.top, 8)
        }
      }

      audioToolsBody
    }
  }

  private var audioToolsBody: some View {
    ScrollView(.vertical) {
      VStack(alignment: .leading, spacing: 6) {
        AudioToolRow(title: "Record Voiceover", subtitle: "Record narration directly on the timeline", icon: "mic.fill", action: actions.openRecord)
        AudioToolRow(title: "Extract Audio", subtitle: "Pull sound from any video clip", icon: "arrow.down.circle", action: actions.openExtractAudio)
        AudioToolRow(title: "Text to Speech", subtitle: "Voice made on this Mac, with synced captions", icon: "waveform.and.mic", action: actions.openTextToSpeech)
      }
      .padding(10)
    }
  }

  private struct AudioToolRow: View {
    let title: String
    let subtitle: String
    let icon: String
    let action: () -> Void
    var body: some View {
      Button(action: action) {
        HStack(spacing: 10) {
          Image(systemName: icon)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(MacTheme.accentText)
            .frame(width: 28, height: 28)
            .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 6))
          VStack(alignment: .leading, spacing: 1.5) {
            Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(MacTheme.textPrimary)
            Text(subtitle).font(.system(size: 10)).foregroundStyle(MacTheme.textMuted).lineLimit(1)
          }
          Spacer()
          Image(systemName: "chevron.right").font(.system(size: 9.5)).foregroundStyle(MacTheme.textMuted)
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
        .background(MacTheme.headerBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 6))
      }
      .buttonStyle(.plain)
    }
  }
}

// MARK: - Native Studio Stickers & Shapes Browser

/// The shapes drawn in code, a picture of the person's own made into a sticker, and drawing on the canvas.
private struct MacDesktopStickersBrowserView: View {
  let model: TimelineEditorModel
  let startDrawing: () -> Void

  @State private var ownPick: PhotosPickerItem?
  @AppStorage("stickers.shapeColor") private var shapeColor = "#ffffff"

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Text("Shapes")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(MacTheme.textSecondary)
        Spacer(minLength: 0)
        PhotosPicker(selection: $ownPick, matching: .images) {
          Image(systemName: "photo.badge.plus")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(MacTheme.textPrimary)
            .frame(width: 26, height: 26)
            .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help("Import custom sticker image")

        Button(action: startDrawing) {
          Image(systemName: "pencil.tip.crop.circle")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(MacTheme.textPrimary)
            .frame(width: 26, height: 26)
            .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help("Draw on canvas")
      }
      .padding(.horizontal, 10)
      .padding(.top, 8)

      shapesBody
    }
    .onChange(of: ownPick) { _, item in
      guard let item else { return }
      ownPick = nil
      Task {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        model.addOwnSticker(data, ext: item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg")
      }
    }
  }

  private var shapesBody: some View {
    let selectedShape = model.selectedShape
    let activeHex = selectedShape?.color ?? shapeColor
    return VStack(alignment: .leading, spacing: 8) {
      MacColorPaletteRow(label: nil, currentHex: activeHex) { hex in
        shapeColor = hex
        if model.selectedShape != nil {
          model.recolorShape(hex)
        }
      }
      .padding(.horizontal, 10)

      ScrollView(.vertical) {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 68, maximum: 92), spacing: 8)], spacing: 8) {
          ForEach(ShapeShelfView.tiles, id: \.self) { s in
            let aspect = ShapeSticker.aspect(s.kind)
            let isLit = selectedShape.map { $0.kind == s.kind && ($0.outline == true) == (s.outline == true) } ?? false
            var shown = s
            shown.color = shapeColor
            return Button {
              if model.isRowLocked(.sticker, row: 0) { model.show("Sticker track is locked", for: 1.4); return }
              model.addShape(shown)
            } label: {
              ZStack {
                RoundedRectangle(cornerRadius: 6)
                  .fill(MacTheme.windowBg)
                ShapeStickerView(shape: shown)
                  .aspectRatio(aspect, contentMode: .fit)
                  .padding(aspect > 1 ? 10 : 14)
              }
              .aspectRatio(1, contentMode: .fit)
              .overlay(
                RoundedRectangle(cornerRadius: 6)
                  .strokeBorder(isLit ? MacTheme.accent : Color.white.opacity(0.07), lineWidth: isLit ? 1.75 : 1)
              )
            }
            .buttonStyle(.plain)
            .help(ShapeSticker.name(s.kind) + (s.outline == true ? " (Outline)" : ""))
            .draggable("va-shape:\(s.kind):\(s.outline == true ? "1" : "0"):\(shapeColor)")
          }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
      }
    }
  }
}

// MARK: - Inline Auto Captions Generator & Caption Templates Browser

private struct MacDesktopCaptionsBrowserView: View {
  let model: TimelineEditorModel
  @Bindable var desktop: MacEditorState
  @Binding var section: String
  let showInlineFilters: Bool
  let actions: MacBrowserActions

  @State private var style = "classic"
  @State private var languages: [Locale] = [Transcriber.defaultLocale]
  @State private var language = ""
  @State private var sourceMode: CaptionSource = .all
  @State private var hasVoiceover = false
  @State private var templateFilter = "All"
  @AppStorage(AutoCaptionsOptions.highlightKey) private var highlight = false
  @AppStorage(AutoCaptionsOptions.fillersKey) private var fillers = false

  private var previewStyles: [CaptionStyle] {
    Array(([CaptionStyle.named("classic")] + CaptionCatalog.shared.styles.filter { $0.id != "classic" }).prefix(4))
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      if showInlineFilters {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 4) {
            ForEach(Offered.captionStyles ? [("Auto", "Auto Captions"), ("Templates", "Templates"), ("Tools", "Import / Tools")] : [("Auto", "Auto Captions"), ("Tools", "Import / Tools")], id: \.0) { k, title in
              Button { section = k } label: {
                Text(title)
                  .font(.system(size: 10.5, weight: section == k ? .semibold : .regular))
                  .foregroundStyle(section == k ? MacTheme.accentText : MacTheme.textSecondary)
                  .padding(.horizontal, 8).padding(.vertical, 3.5)
                  .background(section == k ? MacTheme.toggleWell : MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, 10)
          .padding(.top, 8)
        }
      }

      if section == "Templates", Offered.captionStyles {
        templatesBody
      } else if section == "Tools" {
        toolsBody
      } else {
        autoCaptionsBody
      }
    }
    .task {
      var list = await Transcriber.languages()
      if list.isEmpty { list = [Transcriber.defaultLocale] }
      languages = list
      if language.isEmpty {
        language = AutoCaptionsSheet.startingLanguage(saved: model.store.settings.speechLanguage, offered: list)
      }
      hasVoiceover = model.captionSources().voiceover
    }
  }

  private var autoCaptionsBody: some View {
    VStack(spacing: 0) {
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 12) {
          Text("Auto Captions")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)

          // Source selector
          VStack(alignment: .leading, spacing: 5) {
            Text("Audio source")
              .font(.system(size: 10.5))
              .foregroundStyle(MacTheme.textMuted)
            HStack(spacing: 5) {
              sourcePill("All", mode: .all, enabled: true)
              sourcePill("Video", mode: .video, enabled: true)
              sourcePill("Voiceover", mode: .voiceover, enabled: hasVoiceover)
            }
          }

          // Spoken language dropdown
          VStack(alignment: .leading, spacing: 5) {
            Text("Spoken language")
              .font(.system(size: 10.5))
              .foregroundStyle(MacTheme.textMuted)
            Menu {
              ForEach(languages, id: \.self) { loc in
                let code = loc.identifier(.bcp47)
                let title = Locale.current.localizedString(forIdentifier: code) ?? code
                Button { language = code } label: {
                  if language == code { Label(title, systemImage: "checkmark") } else { Text(title) }
                }
              }
            } label: {
              let shown = Locale.current.localizedString(forIdentifier: language) ?? (language.isEmpty ? "English" : language)
              HStack {
                Text(shown).font(.system(size: 11)).foregroundStyle(MacTheme.textPrimary).lineLimit(1)
                Spacer()
                Image(systemName: "chevron.down").font(.system(size: 9)).foregroundStyle(MacTheme.textMuted)
              }
              .padding(.horizontal, 8).frame(height: 26)
              .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 5))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
          }

          // Starting style preview tiles
          if Offered.captionStyles {
            VStack(alignment: .leading, spacing: 5) {
              Text("Starting template")
                .font(.system(size: 10.5))
                .foregroundStyle(MacTheme.textMuted)
              LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(previewStyles) { s in
                  let on = style == s.id
                  Button { style = s.id } label: {
                    VStack(spacing: 3) {
                      ZStack {
                        RoundedRectangle(cornerRadius: 5).fill(MacTheme.windowBg)
                        CaptionWords(style: s, scale: 0.42).padding(.horizontal, 4)
                      }
                      .frame(height: 44)
                      .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(on ? MacTheme.accent : Color.white.opacity(0.08), lineWidth: on ? 1.75 : 1))
                      Text(s.id == "classic" ? "Default" : s.name)
                        .font(.system(size: 9.5, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? MacTheme.accentText : MacTheme.textSecondary)
                        .lineLimit(1)
                    }
                  }
                  .buttonStyle(.plain)
                }
              }
            }
          }

          // Options checkboxes
          VStack(alignment: .leading, spacing: 7) {
            if Offered.captionStyles { checkboxRow("Auto-highlight keywords", isOn: $highlight) }
            checkboxRow("Identify filler words", isOn: $fillers)
          }
          .padding(.top, 2)
        }
        .padding(12)
      }

      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      // Progress or Generate CTA footer
      VStack(spacing: 6) {
        if let p = model.captionsProgress {
          HStack(spacing: 8) {
            ProgressView(value: p).tint(MacTheme.accent)
            Text("\(Int((p * 100).rounded()))%")
              .font(.system(size: 10.5).monospacedDigit())
              .foregroundStyle(MacTheme.textSecondary)
            Button("Cancel") { model.cancelCaptionsRead() }
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(MacTheme.accentText)
              .buttonStyle(.plain)
          }
        } else {
          Button {
            Task {
              if await model.generateCaptions(
                style: style,
                language: language,
                source: sourceMode,
                highlight: highlight,
                fillers: fillers
              ) {
                desktop.captionTopTab = .captions
                desktop.inspectorCollapsed = false
                if fillers {
                  actions.openTranscript()
                }
              }
            }
          } label: {
            Text(model.hasAnyCaptions ? "Regenerate Captions" : "Generate Auto Captions")
              .font(.system(size: 11.5, weight: .semibold))
              .foregroundStyle(model.laneShape.noPieces ? MacTheme.textMuted : MacTheme.accentForeground)
              .frame(maxWidth: .infinity)
              .frame(height: 30)
              .background(model.laneShape.noPieces ? MacTheme.controlBg : MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
          }
          .buttonStyle(.plain)
          .disabled(model.laneShape.noPieces)
          if model.hasAnyCaptions {
            Button(action: actions.openTranscript) {
              Label("Review Transcript & Filler Words", systemImage: "text.badge.minus")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(MacTheme.accentText)
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
            }
            .buttonStyle(.plain)
          }
        }
      }
      .padding(.horizontal, 12)
      .padding(.vertical, 8)
      .background(MacTheme.headerBg)
    }
  }

  private func sourcePill(_ title: String, mode: CaptionSource, enabled: Bool) -> some View {
    let on = sourceMode == mode
    return Button { sourceMode = mode } label: {
      Text(title)
        .font(.system(size: 10.5, weight: on ? .semibold : .regular))
        .foregroundStyle(!enabled ? MacTheme.textMuted.opacity(0.4) : (on ? MacTheme.accentText : MacTheme.textSecondary))
        .frame(maxWidth: .infinity)
        .frame(height: 24)
        .background(on ? MacTheme.toggleWell : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(on ? MacTheme.accent.opacity(0.85) : Color.clear, lineWidth: 1))
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
  }

  private func checkboxRow(_ title: String, isOn: Binding<Bool>) -> some View {
    Button { isOn.wrappedValue.toggle() } label: {
      HStack(spacing: 6) {
        Image(systemName: isOn.wrappedValue ? "checkmark.square.fill" : "square")
          .font(.system(size: 12))
          .foregroundStyle(isOn.wrappedValue ? MacTheme.accentText : MacTheme.textMuted)
        Text(title)
          .font(.system(size: 11))
          .foregroundStyle(MacTheme.textSecondary)
        Spacer()
      }
    }
    .buttonStyle(.plain)
  }

  private var templatesBody: some View {
    let styles: [CaptionStyle] = {
      var seen = Set<String>()
      return CaptionCatalog.shared.groups(for: templateFilter).flatMap(\.1).filter { seen.insert($0.id).inserted }
    }()
    let activeStyle = model.selectedLine?.style ?? model.captionLines.first?.style
    return VStack(alignment: .leading, spacing: 8) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 4) {
          ForEach(CaptionCatalog.shared.filters, id: \.self) { f in
            Button { templateFilter = f } label: {
              Text(f)
                .font(.system(size: 10, weight: templateFilter == f ? .semibold : .regular))
                .foregroundStyle(templateFilter == f ? MacTheme.accentText : MacTheme.textSecondary)
                .padding(.horizontal, 8).padding(.vertical, 3.5)
                .background(templateFilter == f ? MacTheme.toggleWell : MacTheme.headerBg, in: RoundedRectangle(cornerRadius: 4))
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
      }

      ScrollView(.vertical) {
        if styles.isEmpty && templateFilter == "Favorites" {
          Text("Click the star on any caption style to save it here.")
            .font(.system(size: 11)).foregroundStyle(MacTheme.textSecondary).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).padding(.vertical, 28).padding(.horizontal, 14)
        } else {
          let catalog = CaptionCatalog.shared
          LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(styles, id: \.id) { s in
              let on = activeStyle == s.id
              let fav = catalog.isFavorite(s.id)
              let locked = EditorHostRuntime.shared.isAssetLocked(.captionStyle, id: s.id, builtIn: true)
              VStack(spacing: 4) {
                ZStack(alignment: .topTrailing) {
                  Button {
                    guard EditorHostRuntime.shared.requestAssetAccess(.captionStyle, id: s.id, builtIn: true) else { return }
                    if let line = model.selectedLine ?? model.captionLines.first {
                      model.styleCaptions([line.key], s.id, all: true)
                      model.selectedCaption = line.key
                      desktop.captionTopTab = .templates
                      desktop.inspectorCollapsed = false
                    } else {
                      catalog.recordRecent(s.id)
                      style = s.id
                      section = "Auto"
                    }
                  } label: {
                    ZStack {
                      RoundedRectangle(cornerRadius: 6).fill(MacTheme.windowBg)
                      CaptionWords(style: s, scale: 0.46).padding(.horizontal, 6)
                    }
                    .frame(height: 50)
                    .overlay(alignment: .topLeading) {
                      if locked {
                        Image(systemName: "lock.fill")
                          .font(.system(size: 8.5, weight: .bold))
                          .foregroundStyle(.white.opacity(0.9))
                          .frame(width: 17, height: 17)
                          .background(Color.black.opacity(0.6), in: Circle())
                          .padding(4)
                      }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? MacTheme.accent : Color.white.opacity(0.08), lineWidth: on ? 1.75 : 1))
                  }
                  .buttonStyle(.plain)
                  Button { catalog.toggleFavorite(s.id) } label: {
                    Image(systemName: fav ? "star.fill" : "star")
                      .font(.system(size: 9.5, weight: .semibold))
                      .foregroundStyle(fav ? MacTheme.accent : .white.opacity(0.8))
                      .frame(width: 18, height: 18)
                      .background(Color.black.opacity(0.55), in: Circle())
                      .frame(width: 18, height: 18)
                      .contentShape(Rectangle())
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
          .padding(.horizontal, 10)
          .padding(.bottom, 10)
        }
      }
    }
  }

  private var toolsBody: some View {
    ScrollView(.vertical) {
      VStack(alignment: .leading, spacing: 6) {
        toolRow("Add from Script", subtitle: "Create captions from written lines", icon: "plus.bubble", action: actions.openAddCaptions)
        if model.captionListOpens {
          toolRow("Edit Current Captions", subtitle: "Edit words, timing & style in Inspector", icon: "list.bullet.rectangle", action: actions.openEditCaptions)
        }
        toolRow("Import Subtitles (.srt)", subtitle: "Load an external subtitle file", icon: "square.and.arrow.down", action: actions.importSubtitles)
        if model.hasAnyCaptions {
          toolRow("Export Subtitles (.srt)", subtitle: "Save captions as an .srt file", icon: "square.and.arrow.up", action: actions.exportSubtitles)
        }
        toolRow("Transcript Editor", subtitle: "Edit video directly by cutting spoken words", icon: "text.quote", action: actions.openTranscript)
      }
      .padding(10)
    }
  }

  private func toolRow(_ title: String, subtitle: String, icon: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      HStack(spacing: 10) {
        Image(systemName: icon)
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(MacTheme.accentText)
          .frame(width: 28, height: 28)
          .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 6))
        VStack(alignment: .leading, spacing: 1.5) {
          Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(MacTheme.textPrimary)
          Text(subtitle).font(.system(size: 10)).foregroundStyle(MacTheme.textMuted).lineLimit(1)
        }
        Spacer()
        Image(systemName: "chevron.right").font(.system(size: 9.5)).foregroundStyle(MacTheme.textMuted)
      }
      .padding(.horizontal, 8).padding(.vertical, 7)
      .background(MacTheme.headerBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 6))
    }
    .buttonStyle(.plain)
  }
}
