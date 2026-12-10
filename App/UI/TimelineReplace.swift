// The timeline editor's unified media picker & Replace sheet, with the tabs `Recents | Videos | Photos | Library`.
import SwiftUI
import Photos
import PhotosUI
import AVFoundation
import UniformTypeIdentifiers
import VideoAgentCore

/// What Replace swaps in: a clip of the video and, for a video, where its part starts.
struct ReplacePick {
  let clip: String
  let file: URL
  let photo: Bool
  let start: Double
  let sourceLength: Double?
  /// Where the part chosen with the picker's Trim ends (source seconds, from `start`); nil: from `start` to the end
  /// (Replace's part is the clip's length from `start`).
  var end: Double? = nil
  /// The picker's Trim: the source seconds to add, nil for all of it.
  var part: ClosedRange<Double>? { end.map { start...max(start, $0) } }
}

struct ReplacePicker: View {
  let store: ProjectStore
  /// How long the clip being replaced is on the timeline (seconds): the part to use is as long.
  let length: Double
  /// The timeline's + rather than Replace: whatever is picked comes in whole, several at once.
  var adding = false
  var current: String? = nil
  /// A Background's photo: Photos only.
  var photosOnly = false
  /// Several picked at once (`adding`), in the order tapped.
  var doneMany: (([ReplacePick]) -> Void)? = nil
  /// The video's shape, for the Library tab's cards (made at it); nil: no Library (Replace, a Background's photo).
  var library: TimelineCut.Shape? = nil
  /// A new video that takes its first item's shape: the Library's cards and motions are made at the shape of the first
  /// photo or video picked with them, not the new video's 9:16.
  var libraryFollowsPicks = false
  var collage: (([ReplacePick], CollageLayout) -> Void)? = nil
  var slots: TemplateSlotFilling? = nil
  var slotsDone: (([TemplatePick]) -> Void)? = nil
  var bestMoments: (([TemplateMomentAsk]) -> [Int: Double])? = nil
  var projectClips: [String] = []
  let done: (ReplacePick) -> Void
  let cancel: () -> Void

  @State private var showAlbumSheet = false
  @State private var showCamera = false
  @State private var showFileImporter = false

  @State private var photos = false
  @State private var inLibrary = false
  @AppStorage("libraryShade") private var shadeHex = "#7B61FF"
  @State private var choosing: (clip: String, file: URL)?
  @State private var durations: [String: Double] = [:]
  @State private var thumbs: [String: UIImage] = [:]
  @State private var fromLibrary: PhotosPickerItem?
  @State private var fromLibraryMany: [PhotosPickerItem] = []
  @State private var tooShort: String?
  @State private var chosen: [String] = []
  @State private var importing = 0
  @State private var making: Double?
  @State private var makingID: String?
  /// Real per-clip iCloud/Photos import progress for the bottom tray bar.
  @State private var importCurrentIndex = 0
  @State private var importTotalCount = 0
  @State private var importClipProgress = 0.0
  /// Separate alerts for procedural Library failures vs Photos/iCloud/file import errors.
  @State private var notMade: [String] = []
  @State private var importFailed: [String] = []
  @State private var addingJob: Task<Void, Never>?
  @State private var replaceImportJob: Task<Void, Never>?
  @State private var previewing: String?
  @State private var parts: [String: ClosedRange<Double>] = [:]
  @State private var collaging = false
  @State private var photosLibrary = PhotosLibrary()
  @State private var recentsTab: Bool?
  @State private var highlighting: Int?
  @State private var slotPictures: [String: UIImage] = [:]
  @State private var projectOffer = true
  @State private var slotJob: Task<Void, Never>?

  private var inRecents: Bool {
    return !photosOnly && (recentsTab ?? (adding && (Self.recentsFirst || !Self.libraryKeptClosed && !store.clips.contains { $0.kind == .video })))
  }

  private static var libraryKeptClosed: Bool { ProcessInfo.processInfo.arguments.contains("-uiTestNoPhotoLibrary") }
  private static var recentsFirst: Bool {
    let args = ProcessInfo.processInfo.arguments
    if args.contains("-uiTestNoPhotoLibrary") { return false }
    return !args.contains("-uiPreview") || args.contains("-uiTestPhotoLibrary")
  }

  private var items: [ImportedClip] {
    let shown: [ImportedClip]
    shown = store.clips.filter { photos ? $0.kind == .photo : $0.kind == .video }
    guard let current, let first = shown.first(where: { $0.id == current }) else { return shown }
    return [first] + shown.filter { $0.id != current }
  }

  var body: some View {
    Group {
      if let c = choosing {
        PartChooser(file: c.file, length: length, back: { choosing = nil }) { start, total in
          done(ReplacePick(clip: c.clip, file: c.file, photo: false, start: start, sourceLength: total, end: nil))
        }
      } else {
        picker
          .accessibilityHidden(previewing != nil || collaging || highlighting != nil)
          .allowsHitTesting(previewing == nil && !collaging && highlighting == nil)
          .overlay {
            if let slots, let i = highlighting, slots.fills.indices.contains(i), let fill = slots.fills[i], !fill.photo {
              PartChooser(file: store.clips.first { $0.id == fill.source }?.file, length: slots.slots[i].footage, highlight: true,
                          startAt: fill.start, asset: PhotosLibrary.asset(fill.source), back: { highlighting = nil }) { start, _ in
                slots.setStart(i, start, chosen: true, source: fill.source)
                highlighting = nil
              }
              .background(VA.bg.ignoresSafeArea())
            }
          }
          .overlay {
            if let id = previewing, let src = previewSource(for: id) {
              PickerPreview(source: src, number: chosen.firstIndex(of: id).map { $0 + 1 }, chosenCount: chosen.count, part: parts[id],
                            toggle: { toggle(id) },
                            trimmed: { part in parts[id] = part; if !chosen.contains(id) { chosen.append(id) }; previewing = nil },
                            add: {
                              if !chosen.contains(id) { chosen.append(id) }
                              previewing = nil
                              if addingJob == nil { addingJob = Task { await addChosen(); addingJob = nil } }
                            },
                            waiting: importing > 0,
                            back: { previewing = nil })
                .background(VA.bg.ignoresSafeArea())
            }
          }
          .overlay {
            if collaging {
              CollageLayouts(count: chosen.count, aspect: library?.aspect ?? 9.0 / 16, pick: { layout in
                collaging = false
                if addingJob == nil { addingJob = Task { await addChosen(collage: layout); addingJob = nil } }
              }, back: { collaging = false })
            }
          }
      }
    }
    .background(VA.bg.ignoresSafeArea())
    .preferredColorScheme(.dark)
    .onAppear {
      if current != nil || photosOnly { photos = true }
    }
    .onDisappear {
      addingJob?.cancel()
      slotJob?.cancel()
      replaceImportJob?.cancel()
    }
    .sheet(isPresented: $showAlbumSheet) {
      PhotosAlbumPickerSheet(library: photosLibrary) { showAlbumSheet = false }
        .presentationDetents([.medium, .large])
    }
    .fullScreenCover(isPresented: $showCamera) {
      VidAgentCameraView { takes in
        showCamera = false
        guard !takes.isEmpty else { return }
        handleCameraTakes(takes)
      }
    }
    .fileImporter(
      isPresented: $showFileImporter,
      allowedContentTypes: photosOnly ? [.image] : (!adding && current == nil ? [.movie] : [.movie, .image]),
      allowsMultipleSelection: adding
    ) { result in
      guard case .success(let urls) = result, !urls.isEmpty else { return }
      handleFileImport(urls)
    }
    .alert("Too short", isPresented: Binding(get: { tooShort != nil }, set: { if !$0 { tooShort = nil } })) {
      Button("OK", role: .cancel) {}
    } message: { Text(tooShort ?? "") }
    .alert("Couldn't import media", isPresented: Binding(get: { !importFailed.isEmpty }, set: { if !$0 { importFailed = [] } })) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("\(importFailed.joined(separator: ", ")) couldn't be imported. Check your internet connection and available storage, then try again.")
    }
    .alert("Couldn't make it", isPresented: Binding(get: { !notMade.isEmpty }, set: { if !$0 { notMade = [] } })) {
      Button("OK", role: .cancel) {}
    } message: { Text("\(notMade.joined(separator: ", ")) couldn't be made on this Mac. Check there's room for it, then try Add again.") }
  }

  private func previewSource(for id: String) -> PickerPreview.Source? {
    if id.hasPrefix(PhotosLibrary.prefix) {
      return PhotosLibrary.asset(id).map(PickerPreview.Source.asset)
    }
    if let shape = library {
      if let m = LibraryPick.motion(id) { return .libraryMotion(m, shape) }
      if let card = LibraryPick.card(id, shade: LibraryCard.RGB(hex: shadeHex) ?? .init(r: 0, g: 0, b: 0)) {
        return .libraryCard(card, shape)
      }
    }
    return store.clips.first(where: { $0.id == id }).map(PickerPreview.Source.clip)
  }

  private var picker: some View {
    VStack(spacing: 0) {
      classicHeader
      classicTabBar

      Group {
        classicContent
      }
      .allowsHitTesting(addingJob == nil && slotJob == nil && replaceImportJob == nil)

      if let slots {
        if projectOffer, !projectClips.isEmpty, slots.filled == 0 { projectCard(slots) }
        TemplateSlotTray(filling: slots, picture: { thumbs[$0] ?? slotPictures[$0] }, open: { i in
          if slots.fills[i]?.photo == false { highlighting = i }
        }, next: {
          if slotJob == nil { slotJob = Task { await nextWithSlots(); slotJob = nil } }
        }, busy: slotJob != nil || importing > 0 ? "Bringing in your clips…" : nil)
        .task(id: slots.revision) { await loadSlotPictures(slots) }
        .onChange(of: slots.revision, initial: true) { if let bestMoments { slots.apply(moments: bestMoments(slots.asks)) } }
      } else if adding && (!chosen.isEmpty || importing > 0 || addingJob != nil) {
        classicBottomBar
      }
    }
    .task(id: items.map(\.id)) { await loadThumbs() }
    .task { await arrivalForUITest() }
    .onChange(of: fromLibraryMany) { _, picked in
      guard !picked.isEmpty else { return }
      fromLibraryMany = []
      importing += picked.count
      let taskID = EditorTaskCenter.shared.beginImport(
        projectDir: store.dir,
        title: "Importing from Photos",
        total: picked.count
      )
      Task {
        defer { EditorTaskCenter.shared.finishImport(taskID) }
        await InOrder.run(picked, { await store.importMovie($0) }) { _, c in
          if let c {
            if slots != nil { Task { await fillSlot(arrived: c) } }
            else { chosen.append(c.id) }
          }
          EditorTaskCenter.shared.advanceImport(taskID, failed: c == nil, detail: c?.file.lastPathComponent)
          importing = max(0, importing - 1)
        }
      }
    }
    .onChange(of: fromLibrary) { _, item in
      guard let item else { return }
      fromLibrary = nil
      replaceImportJob?.cancel()
      importing += 1
      replaceImportJob = Task {
        defer { importing = max(0, importing - 1); replaceImportJob = nil }
        guard let c = await store.importMovie(item), !Task.isCancelled else { return }
        await pick(c)
      }
    }
  }

  // MARK: Header, tabs, content & bottom bar

  private var classicHeader: some View {
    HStack {
      Button { addingJob?.cancel(); slotJob?.cancel(); replaceImportJob?.cancel(); cancel() } label: {
        Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
      }
      .accessibilityLabel("Close")
      .accessibilityIdentifier("timeline.replaceClose")
      Spacer()
      Group {
        if adding {
          PhotosPicker(selection: $fromLibraryMany, maxSelectionCount: 0, selectionBehavior: .ordered, matching: .any(of: [.videos, .images]),
                       preferredItemEncoding: .current) { libraryIcon }
        } else {
          PhotosPicker(selection: $fromLibrary, matching: photos ? .images : .videos, preferredItemEncoding: .current) { libraryIcon }
        }
      }
      .accessibilityLabel("From Photos")
      .accessibilityIdentifier("timeline.replaceFromPhotos")
      .disabled(addingJob != nil || slotJob != nil || replaceImportJob != nil)
    }
    .foregroundStyle(VA.text)
    .padding(.horizontal, 8)
  }

  @ViewBuilder private var classicTabBar: some View {
    if !photosOnly {
      HStack(spacing: 0) {
        if adding { tab("Recents", on: inRecents) { recentsTab = true; inLibrary = false } }
        if !adding || store.clips.contains(where: { $0.kind == .video }) {
          tab("Videos", on: !photos && !inLibrary && !inRecents) { photos = false; inLibrary = false; recentsTab = false }
        }
        if !adding || store.clips.contains(where: { $0.kind == .photo }) {
          tab("Photos", on: photos && !inLibrary && !inRecents) { photos = true; inLibrary = false; recentsTab = false }
        }
        if adding, library != nil { tab("Library", on: inLibrary && !inRecents) { inLibrary = true; recentsTab = false } }
      }
    }
  }

  @ViewBuilder private var classicContent: some View {
    if adding, inRecents {
      PhotosLibraryGrid(library: photosLibrary, chosen: $chosen, parts: parts, preview: slots == nil ? { previewing = $0 } : nil,
                       slots: slots, fillSlot: { id, photo, duration in fillSlot(id, photo: photo, duration: duration) })
    } else if adding, inLibrary, let library {
      LibraryGrid(shape: library, chosen: $chosen)
    } else {
      ScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
          ForEach(items) { c in tile(c) }
        }
      }
    }
  }

  private var classicBottomBar: some View {
    HStack(spacing: 10) {
      if collage != nil, chosen.count >= 2, making == nil, importing == 0 {
        Button { collaging = true } label: {
          Text("Collage").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
            .padding(.horizontal, 16).frame(minHeight: 44)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(VA.text, lineWidth: 1))
        }
        .disabled(addingJob != nil)
        .accessibilityIdentifier("timeline.collage")
      }
      Button { if addingJob == nil { addingJob = Task { await addChosen(); addingJob = nil } } } label: {
        Text(making.map { "Making… \(Int($0 * 100))%" } ?? (importing > 0 ? "Bringing in \(importing)…" : "Add (\(chosen.count))")).font(.subheadline.weight(.semibold)).foregroundStyle(.black)
          .frame(maxWidth: .infinity, minHeight: 44).background(VA.gold, in: RoundedRectangle(cornerRadius: 8))
      }
      .disabled(importing > 0 || chosen.isEmpty)
      .accessibilityIdentifier("timeline.addMediaDone")
    }
    .padding(.horizontal, 16).padding(.vertical, 8)
  }

  // MARK: Camera, Files & Replace from Photos handlers

  private func handleCameraTakes(_ takes: [URL]) {
    var added: [ImportedClip] = []
    for url in takes {
      if let clip = store.adoptMade(url, prefix: "camera") { added.append(clip) }
    }
    guard !added.isEmpty else { return }
    if slots != nil {
      Task {
        for c in added { await fillSlot(arrived: c) }
      }
    } else if adding {
      for c in added { chosen.append(c.id) }
    } else if let first = added.first {
      Task { await pick(first) }
    }
  }

  private func handleFileImport(_ urls: [URL]) {
    importing += urls.count
    replaceImportJob?.cancel()
    let taskID = EditorTaskCenter.shared.beginImport(
      projectDir: store.dir,
      title: "Importing files",
      total: urls.count
    )
    let task = Task {
      defer {
        EditorTaskCenter.shared.finishImport(taskID)
        importing = max(0, importing - urls.count)
      }
      let added = await store.importFilesOffMain(urls.map { (url: $0, folder: nil) }) { done, name in
        Task { @MainActor in
          EditorTaskCenter.shared.advanceImport(taskID, completed: done, detail: name)
        }
      }
      guard !Task.isCancelled else { return }
      if added.isEmpty {
        importFailed = urls.map(\.lastPathComponent)
        return
      }
      if slots != nil {
        for entry in added { await fillSlot(arrived: entry.clip) }
      } else if adding {
        for entry in added { chosen.append(entry.clip.id) }
      } else if let first = added.first?.clip {
        await pick(first)
      }
    }
    if !adding { replaceImportJob = task }
  }

  private func tab(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 8) {
        Text(title).font(.subheadline.weight(on ? .semibold : .regular)).foregroundStyle(on ? VA.text : VA.dim)
        Rectangle().fill(on ? VA.text : .clear).frame(height: 2)
      }
      .frame(maxWidth: .infinity).padding(.top, 10)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.replaceTab." + title)
  }

  private var libraryIcon: some View {
    Image(systemName: "photo.badge.plus").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
  }

  private func toggle(_ id: String) {
    if let i = chosen.firstIndex(of: id) { chosen.remove(at: i) } else { chosen.append(id) }
  }

  private func tile(_ c: ImportedClip) -> some View {
    let part = parts[c.id]
    let d = part.map { $0.upperBound - $0.lowerBound } ?? durations[c.id]
    let isPhoto = c.kind == .photo
    let short = !adding && !isPhoto && (d.map { $0.isFinite && $0 < length - 0.01 } ?? false)
    let number = chosen.firstIndex(of: c.id).map { $0 + 1 }
    let picture = ZStack(alignment: .bottomTrailing) {
      Color(VA.card).aspectRatio(1, contentMode: .fit)
        .overlay { if let t = thumbs[c.id] { Image(uiImage: t).resizable().scaledToFill().allowsHitTesting(false) } }
        .clipped()
      if let d, d.isFinite, !isPhoto {
        Text(TimelineEditor.totalClock(d)).font(.caption2.monospacedDigit().weight(.medium)).foregroundStyle(.white)
          .padding(.horizontal, 5).padding(.vertical, 2)
          .background(.black.opacity(0.45), in: Capsule())
          .padding(5)
      }
    }
    .opacity(short ? 0.4 : 1)
    .overlay(alignment: .bottomLeading) {
      if c.id == current {
        Text("Added").font(.caption2.weight(.semibold)).foregroundStyle(.white)
          .padding(.horizontal, 6).padding(.vertical, 3).background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4)).padding(5)
      } else if part != nil {
        Image(systemName: "scissors").font(.system(size: 10, weight: .bold)).foregroundStyle(.black)
          .frame(width: 20, height: 20).background(VA.gold, in: Circle()).padding(5)
          .accessibilityIdentifier("timeline.pickerTrimmed." + c.id)
      }
    }
    return Group {
      if let slots {
        let dim = slots.dimmed(duration: isPhoto ? nil : durations[c.id], photo: isPhoto), count = slots.count(of: c.id)
        Button { fillSlot(c.id, photo: isPhoto, duration: isPhoto ? nil : durations[c.id]) } label: { picture.opacity(dim ? 0.35 : 1) }
          .buttonStyle(.plain)
          .disabled(dim)
          .overlay(alignment: .topTrailing) { TemplateSlotCount(count: count) }
          .accessibilityLabel(c.id)
          .accessibilityValue(count > 0 ? "×\(count)" : dim && slots.next != nil ? "Too short" : "")
          .accessibilityIdentifier("timeline.replaceItem." + c.id)
      } else if adding {
        Button { previewing = c.id } label: { picture }
          .buttonStyle(.plain)
          .accessibilityLabel("Look at " + c.id)
          .accessibilityValue(isPhoto ? "" : d.map { TimelineEditor.totalClock($0) } ?? "")
          .accessibilityIdentifier("timeline.pickerPreview." + c.id)
          .overlay(alignment: .topTrailing) {
            Button { toggle(c.id) } label: { PickCircle(number: number) }
              .buttonStyle(.plain)
              .accessibilityValue(number.map(String.init) ?? "")
              .accessibilityLabel(c.id + (part != nil ? ", trimmed" : ""))
              .accessibilityIdentifier("timeline.replaceItem." + c.id)
          }
      } else {
        Button { Task { await pick(c) } } label: { picture }
          .buttonStyle(.plain)
          .accessibilityValue(number.map(String.init) ?? "")
          .accessibilityLabel(c.id + (short ? ", too short" : ""))
          .accessibilityIdentifier("timeline.replaceItem." + c.id)
      }
    }
  }


  private func fillSlot(_ id: String, photo: Bool, duration: Double?) {
    slots?.fill(id, photo: photo, duration: duration)
  }

  private func fillSlot(arrived c: ImportedClip) async {
    if c.kind == .photo { fillSlot(c.id, photo: true, duration: nil); return }
    var d = durations[c.id]
    if d == nil {
      let raw = try? await AVURLAsset(url: c.file).load(.duration).seconds
      if let raw, raw.isFinite, raw > 0 { d = raw; durations[c.id] = raw }
    }
    fillSlot(c.id, photo: false, duration: d)
  }

  private func loadSlotPictures(_ slots: TemplateSlotFilling) async {
    for case let fill? in slots.fills where fill.source.hasPrefix(PhotosLibrary.prefix) && slotPictures[fill.source] == nil {
      guard let asset = PhotosLibrary.asset(fill.source) else { continue }
      let o = PHImageRequestOptions()
      o.deliveryMode = .highQualityFormat
      o.isNetworkAccessAllowed = true
      o.resizeMode = .fast
      let image: UIImage? = await withCheckedContinuation { done in
        var answered = false
        photosLibrary.images.requestImage(for: asset, targetSize: CGSize(width: 240, height: 240), contentMode: .aspectFill, options: o) { image, _ in
          if !answered { answered = true; done.resume(returning: image) }
        }
      }
      if Task.isCancelled { return }
      if let image { slotPictures[fill.source] = image }
    }
  }

  private func nextWithSlots() async {
    guard let slots, slots.complete else { return }
    var picks: [TemplatePick] = []
    for (i, slot) in slots.slots.enumerated() {
      guard let fill = slots.fills[i] else { return }
      let media: TemplateMedia
      if fill.source.hasPrefix(PhotosLibrary.prefix) {
        guard let asset = PhotosLibrary.asset(fill.source) else { importFailed = ["A photo or video from Photos"]; return }
        media = .asset(asset)
      } else {
        media = .clip(project: store.name, id: fill.source)
      }
      picks.append(TemplatePick(slot: slot.id, media: media, start: fill.photo ? nil : fill.start))
    }
    slotsDone?(picks)
  }

  private func projectCard(_ slots: TemplateSlotFilling) -> some View {
    let own = projectClips.compactMap { id in store.clips.first { $0.id == id } }
    return VStack(spacing: 10) {
      HStack(spacing: 10) {
        ZStack {
          ForEach(Array(own.prefix(3).enumerated().reversed()), id: \.element.id) { k, c in
            Color(VA.bg).frame(width: 34, height: 34)
              .overlay { if let t = thumbs[c.id] { Image(uiImage: t).resizable().scaledToFill() } }
              .clipShape(RoundedRectangle(cornerRadius: 6))
              .offset(x: CGFloat(k) * -7)
              .opacity(1 - Double(k) * 0.3)
          }
        }
        .padding(.leading, CGFloat(min(own.count, 3) - 1) * 7)
        Text("Add clips from project?").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        Spacer(minLength: 4)
        Button { withAnimation(.snappy) { projectOffer = false } } label: {
          Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(VA.text)
            .frame(width: 26, height: 26).background(VA.ink.opacity(0.12), in: Circle())
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("No thanks")
        .accessibilityIdentifier("template.slots.projectClose")
      }
      Button {
        Task {
          var resolved: [(source: String, photo: Bool, duration: Double?)] = []
          for c in own {
            if c.kind == .photo {
              resolved.append((source: c.id, photo: true, duration: nil))
            } else {
              var dur = durations[c.id] ?? store.analysis(for: c.id)?.duration
              if dur == nil {
                let d = (try? await AVURLAsset(url: c.file).load(.duration).seconds) ?? 0
                if d.isFinite && d > 0 {
                  durations[c.id] = d
                  dur = d
                }
              }
              resolved.append((source: c.id, photo: false, duration: dur))
            }
          }
          slots.fillInOrder(resolved)
          withAnimation(.snappy) { projectOffer = false }
        }
      } label: {
        Text("Use").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
          .frame(maxWidth: .infinity, minHeight: 44).background(VA.ink.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("template.slots.projectUse")
    }
    .padding(12)
    .background(VA.card, in: RoundedRectangle(cornerRadius: 14))
    .padding(.horizontal, 12).padding(.bottom, 8)
    .transition(.move(edge: .bottom).combined(with: .opacity))
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("template.slots.projectCard")
  }

  /// Validates the clip before adding: rejects 0-byte / unreadable photos & videos cleanly so Add never silently no-ops.
  private func pickFor(_ c: ImportedClip) async -> ReplacePick? {
    let size = (try? c.file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    guard size > 0 else { return nil }
    if c.kind == .photo {
      let valid = await Task.detached(priority: .userInitiated) { PhotoLoader.size(c.file) != nil }.value
      guard valid else { return nil }
      return ReplacePick(clip: c.id, file: c.file, photo: true, start: 0, sourceLength: nil)
    }
    var d = durations[c.id] ?? 0
    if durations[c.id] == nil {
      let raw = (try? await AVURLAsset(url: c.file).load(.duration).seconds) ?? 0
      d = raw.isFinite ? raw : 0
      if d > 0 { durations[c.id] = d }
    }
    guard d.isFinite && d > 0 else { return nil }
    let part = parts[c.id]
    let clampedEnd = part.map { min(d, max($0.lowerBound, $0.upperBound)) }
    let clampedStart = part.map { min(d, max(0, $0.lowerBound)) } ?? 0
    return ReplacePick(clip: c.id, file: c.file, photo: false, start: clampedStart, sourceLength: d, end: clampedEnd)
  }

  /// Add (n), or Collage's layout picked (`collage`): imports Photos assets with real per-clip iCloud progress &
  /// cancellation, builds Library pieces, validates every clip, and reports separate Photos vs Library errors.
  private func addChosen(collage layout: CollageLayout? = nil) async {
    var picks: [ReplacePick] = []
    var failedLibrary: [String] = []
    var failedImport: [String] = []
    importing += 1
    defer {
      importing = max(0, importing - 1)
      making = nil
      makingID = nil
      importCurrentIndex = 0
      importTotalCount = 0
      importClipProgress = 0
    }
    let photosPicks = chosen.filter { $0.hasPrefix(PhotosLibrary.prefix) }
    var copied: [String: ImportedClip] = [:]
    let liveMotion = photosLibrary.kind == .live
    if !photosPicks.isEmpty {
      importTotalCount = photosPicks.count
      let taskID = EditorTaskCenter.shared.beginImport(
        projectDir: store.dir,
        title: "Importing from Photos",
        total: photosPicks.count
      )
      defer { EditorTaskCenter.shared.finishImport(taskID) }
      for (idx, id) in photosPicks.enumerated() {
        if Task.isCancelled { return }
        importCurrentIndex = idx + 1
        importClipProgress = 0
        guard let asset = PhotosLibrary.asset(id) else {
          EditorTaskCenter.shared.advanceImport(taskID, failed: true)
          continue
        }
        let clip = await store.importAsset(asset, preferLiveVideo: liveMotion) { p in
          Task { @MainActor in
            if importCurrentIndex == idx + 1 { importClipProgress = p }
            EditorTaskCenter.shared.updateImportItemProgress(taskID, fraction: p)
          }
        }
        if Task.isCancelled { return }
        if let clip { copied[id] = clip }
        EditorTaskCenter.shared.advanceImport(taskID, failed: clip == nil, detail: clip?.file.lastPathComponent)
      }
    }
    if Task.isCancelled { return }

    var pieceShape = library
    if let shape = library, libraryFollowsPicks, layout == nil {
      let black = LibraryCard.RGB(r: 0, g: 0, b: 0)
      let first = chosen.lazy.filter { LibraryPick.card($0, shade: black) == nil && LibraryPick.motion($0) == nil }
        .compactMap { id in id.hasPrefix(PhotosLibrary.prefix) ? copied[id] : store.clips.first { $0.id == id } }.first
      var size: CGSize?
      if let first {
        if first.kind == .photo { size = PhotoLoader.size(first.file) }
        else if let (n, xf) = await TimelineEditorModel.videoGeometry(first.file) {
          let r = CGRect(origin: .zero, size: n).applying(xf); size = CGSize(width: abs(r.width), height: abs(r.height))
        }
      }
      pieceShape = LibraryCard.videoShape(shape, followsPicks: true, firstPicture: size)
    }

    for (k, id) in chosen.enumerated() {
      var clip = store.clips.first { $0.id == id }
      var isLibraryPiece = false
      if id.hasPrefix(PhotosLibrary.prefix) {
        clip = copied[id]
        if let clip {
          if let part = parts.removeValue(forKey: id) { parts[clip.id] = part }
          chosen[k] = clip.id
        } else {
          failedImport.append("A photo or video from Photos")
          continue
        }
      } else if let library = pieceShape, let card = LibraryPick.card(id, shade: LibraryCard.RGB(hex: shadeHex) ?? .init(r: 0, g: 0, b: 0)) {
        isLibraryPiece = true
        clip = await store.libraryCard(card, width: library.width, height: library.height)
        if clip == nil { failedLibrary.append(card.name); continue }
      } else if let library = pieceShape, let motion = LibraryPick.motion(id) {
        isLibraryPiece = true
        makingID = id
        clip = await store.libraryMotion(motion, width: library.width, height: library.height) { p in
          Task { @MainActor in if makingID == id { making = p } }
        }
        makingID = nil; making = nil
        if clip == nil { failedLibrary.append(motion.name); continue }
      }
      if Task.isCancelled { return }
      if let clip {
        if let p = await pickFor(clip) {
          picks.append(p)
        } else if isLibraryPiece {
          failedLibrary.append(clip.id)
        } else {
          failedImport.append(clip.id)
        }
      }
    }
    guard !Task.isCancelled else { return }
    if failedImport.isEmpty && failedLibrary.isEmpty {
      if layout != nil, let collage, let l = picks.count == layout?.cells.count ? layout : CollageLayout.layouts(for: picks.count).first {
        collage(picks, l)
      } else if !picks.isEmpty {
        doneMany?(picks)
      }
    } else if !failedImport.isEmpty {
      importFailed = failedImport
    } else {
      notMade = failedLibrary
    }
  }

  private func pick(_ c: ImportedClip) async {
    let size = (try? c.file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    guard size > 0 else {
      importFailed = [c.id]
      return
    }
    if c.kind == .photo {
      let valid = await Task.detached(priority: .userInitiated) { PhotoLoader.size(c.file) != nil }.value
      guard valid else { importFailed = [c.id]; return }
      done(ReplacePick(clip: c.id, file: c.file, photo: true, start: 0, sourceLength: nil))
      return
    }
    var d = durations[c.id] ?? 0
    if durations[c.id] == nil {
      let raw = (try? await AVURLAsset(url: c.file).load(.duration).seconds) ?? 0
      d = raw.isFinite ? raw : 0
      if d > 0 { durations[c.id] = d }
    }
    guard d.isFinite && d > 0 else {
      importFailed = [c.id]
      return
    }
    guard d >= length - 0.01 else {
      tooShort = "\(c.id) is \(String(format: "%.1f", d)) s; the clip you're replacing is \(String(format: "%.1f", length)) s."
      return
    }
    choosing = (c.id, c.file)
  }

  private func arrivalForUITest() async {
    let args = ProcessInfo.processInfo.arguments
    guard args.contains("-uiPreview"), args.contains("-uiTestPickerArrival"),
          let src = store.clips.first(where: { $0.kind == .video })?.file else { return }
    try? await Task.sleep(for: .seconds(1.5))
    guard !Task.isCancelled else { return }
    let copy = FileManager.default.temporaryDirectory.appendingPathComponent("arrived.\(src.pathExtension)")
    try? FileManager.default.removeItem(at: copy)
    guard (try? FileManager.default.copyItem(at: src, to: copy)) != nil else { return }
    _ = store.adoptNamed(copy)
  }

  private func loadThumbs() async {
    for c in items where thumbs[c.id] == nil {
      if Task.isCancelled { return }
      if c.kind == .photo {
        let file = c.file
        let loaded = await Task.detached(priority: .userInitiated) {
          PhotoLoader.load(file, maxSide: 300).map { UIImage(cgImage: $0) }
        }.value
        if Task.isCancelled { return }
        if let loaded { thumbs[c.id] = loaded }
        continue
      }
      let asset = AVURLAsset(url: c.file)
      let d = try? await asset.load(.duration).seconds
      if Task.isCancelled { return }
      if let d, d.isFinite, d > 0 { durations[c.id] = d }
      let gen = AVAssetImageGenerator(asset: asset)
      gen.appliesPreferredTrackTransform = true
      gen.maximumSize = CGSize(width: 300, height: 300)
      let cg = try? await gen.image(at: CMTime(seconds: 0.5, preferredTimescale: 600)).image
      if Task.isCancelled { return }
      if let cg { thumbs[c.id] = UIImage(cgImage: cg) }
    }
  }
}

/// The part of a video to use: the window (the clip's length) stays in the middle and the video's filmstrip slides
/// under it; the window's part plays above with HDR tone-mapping and clean offline retry.
struct PartChooser: View {
  let file: URL?
  let length: Double
  var highlight = false
  var startAt = 0.0
  var asset: PHAsset? = nil
  let back: () -> Void
  let confirm: (Double, Double) -> Void
  @State private var start = 0.0
  @State private var total = 0.0
  @State private var from: Double?
  @State private var frames: [UIImage] = []
  @State private var player = AVPlayer()
  @State private var looper: Any?
  @State private var loadFailed = false
  @State private var retryToken = 0

  var body: some View {
    VStack(spacing: 0) {
      if highlight {
        Text("Drag to select your highlight moment").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
          .multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 44).padding(.horizontal, 16)
          .accessibilityAddTraits(.isHeader)
          .accessibilityIdentifier("template.highlight.title")
      }
      Group {
        if loadFailed {
          VStack(spacing: 12) {
            Image(systemName: "icloud.slash").font(.system(size: 32)).foregroundStyle(VA.dim)
            Text("Couldn't load video")
              .font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
            Button("Retry") {
              loadFailed = false
              retryToken += 1
            }
            .font(.subheadline.weight(.semibold)).foregroundStyle(.black)
            .padding(.horizontal, 18).padding(.vertical, 9)
            .background(VA.gold, in: Capsule())
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(Color.black)
        } else {
          PlayerLayerView(player: player)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      }
      .padding(.top, 8)
      GeometryReader { geo in
        let window = geo.size.width * 0.62, pps = window / max(length, 0.1)
        let left = (geo.size.width - window) / 2
        ZStack(alignment: .leading) {
          HStack(spacing: 0) {
            ForEach(frames.indices, id: \.self) { k in
              Image(uiImage: frames[k]).resizable().scaledToFill()
                .frame(width: max(1, total * pps / CGFloat(max(1, frames.count))), height: 56).clipped()
            }
          }
          .offset(x: left - start * pps)
          Path { p in
            p.addRect(CGRect(x: 0, y: 0, width: geo.size.width, height: 56)); p.addRect(CGRect(x: left, y: 0, width: window, height: 56))
          }
          .fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
          RoundedRectangle(cornerRadius: 3)
            .stroke(.white, lineWidth: 2)
            .frame(width: window, height: 56).offset(x: left)
        }
        .frame(width: geo.size.width, height: 56, alignment: .leading)
        .clipped()
        .contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 1)
            .onChanged { g in
              let s = from ?? start
              if from == nil { from = s; player.pause() }
              start = min(max(0, s - g.translation.width / pps), max(0, total - length))
            }
            .onEnded { _ in from = nil; play() }
        )
        .accessibilityElement()
        .accessibilityLabel("Part to use")
        .accessibilityValue(String(format: "from %.1f seconds", start))
        .accessibilityAdjustableAction { d in start = min(max(0, start + (d == .increment ? 1 : -1)), max(0, total - length)); play() }
        .accessibilityIdentifier(highlight ? "template.highlight.strip" : "timeline.replaceStrip")
      }
      .frame(height: 56)
      .padding(.top, 16)
      Text(String(format: "%.1fs", length)).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(VA.text)
        .padding(.top, 10)
      if highlight {
        HStack {
          Button { player.pause(); back() } label: {
            Image(systemName: "xmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
              .background(VA.card, in: Circle())
          }
          .accessibilityLabel("Cancel")
          .accessibilityIdentifier("template.highlight.cancel")
          Spacer()
          Button { player.pause(); confirm(start, total) } label: {
            Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
              .background(VA.card, in: Circle())
          }
          .disabled(total <= 0)
          .accessibilityLabel("Done")
          .accessibilityIdentifier("template.highlight.done")
        }
        .foregroundStyle(VA.text)
        .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 20)
      } else {
        HStack {
          Button(action: back) {
            Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
          }
          .foregroundStyle(VA.text)
          .accessibilityLabel("Back")
          .accessibilityIdentifier("timeline.replaceBack")
          Spacer()
          Button { player.pause(); confirm(start, total) } label: {
            Text("Confirm").font(.subheadline.weight(.semibold)).foregroundStyle(.black)
              .padding(.horizontal, 14).padding(.vertical, 7).background(VA.gold, in: RoundedRectangle(cornerRadius: 7))
          }
          .disabled(total <= 0)
          .opacity(total <= 0 ? 0.5 : 1)
          .accessibilityIdentifier("timeline.replaceConfirm")
        }
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 20)
      }
    }
    .task(id: retryToken) { await load() }
    .onDisappear { player.pause(); if let looper { player.removeTimeObserver(looper); self.looper = nil } }
  }

  private func load() async {
    loadFailed = false
    var found: AVAsset? = file.map { AVURLAsset(url: $0) }
    if found == nil, let inPhotos = self.asset { found = await PickerPreview.requestAVAsset(inPhotos) }
    guard !Task.isCancelled else { return }
    guard let asset = found else { loadFailed = true; return }
    let dur = (try? await asset.load(.duration).seconds) ?? 0
    total = dur.isFinite && dur > 0 ? dur : 0
    guard !Task.isCancelled else { return }
    guard total > 0 else { loadFailed = true; return }
    start = min(max(0, startAt), max(0, total - length))
    let item = await SDRPlayer.item(asset: asset)
    guard !Task.isCancelled else { return }
    player.replaceCurrentItem(with: item)
    if let looper { player.removeTimeObserver(looper); self.looper = nil }
    looper = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { t in
      MainActor.assumeIsolated { if t.seconds >= start + length { play() } }
    }
    play()
    let gen = AVAssetImageGenerator(asset: asset)
    gen.appliesPreferredTrackTransform = true
    gen.maximumSize = CGSize(width: 120, height: 120)
    let n = max(4, min(30, Int(total / max(length, 0.1) * 6)))
    var out: [UIImage] = []
    for k in 0..<n {
      if Task.isCancelled { return }
      if let cg = try? await gen.image(at: CMTime(seconds: total * (Double(k) + 0.5) / Double(n), preferredTimescale: 600)).image {
        out.append(UIImage(cgImage: cg))
      }
    }
    frames = out
  }

  private func play() {
    player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    player.play()
  }
}
