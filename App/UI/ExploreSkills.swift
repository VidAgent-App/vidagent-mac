// Explore › Skills: native, reversible tools for selected project media (the flow around them is SkillFlow.swift). Remove background keeps the original
// files and saves the person-cutout look per clip, even before the first edit is made.
import SwiftUI
import PhotosUI
import Vision
import CoreImage
import AVFoundation
import UniformTypeIdentifiers
import VideoAgentCore

struct SkillsGallery: View {
  @Bindable var library: ProjectLibrary
  @State private var open: Skill?
  private var thumbs: [URL] { Array(library.summaries.filter(\.started).compactMap(\.thumb).prefix(6)) }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12, alignment: .top)], spacing: 16) {
        Button { open = .voiceEnhance } label: { VoiceEnhanceTile() }
          .buttonStyle(.plain).accessibilityIdentifier("skill-voice-enhance")
        Button { open = .removeBackground } label: {
          VStack(alignment: .leading, spacing: 6) {
            Color.clear.aspectRatio(4.0 / 5.0, contentMode: .fit)
              .overlay { RemoveBackgroundTile(thumbs: thumbs) }
              .clipShape(RoundedRectangle(cornerRadius: 14))
            Text("Remove background").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
            Text("Keep the person. Choose what goes behind them.").font(.caption).foregroundStyle(VA.dim)
              .lineLimit(2).multilineTextAlignment(.leading)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("skill-remove-background")
      }
    }
    .sheet(item: $open) { skill in SkillSheet(library: library, skill: skill).macSheet(big: true) }
  }
}

/// The card's picture: a frame of one of your videos with someone in it, the background sweeping away behind them
/// (a drawn one when there's no such video yet).
struct RemoveBackgroundTile: View {
  let thumbs: [URL]
  @State private var before: UIImage?
  @State private var after: UIImage?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    // the line sweeps back and forth, worked out from the clock each frame (so the line and the cut always agree);
    // with Reduce Motion it holds still
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { tl in
      let t = tl.date.timeIntervalSinceReferenceDate
      let split = 0.5 + 0.2 * sin(t * 2 * .pi / 4.4)
      GeometryReader { geo in
        ZStack(alignment: .leading) {
          Group {
            if let after { Image(uiImage: after).resizable().scaledToFill() } else { placeholder(cut: true) }
          }
          .frame(width: geo.size.width, height: geo.size.height).clipped()
          Group {
            if let before { Image(uiImage: before).resizable().scaledToFill() } else { placeholder(cut: false) }
          }
          .frame(width: geo.size.width, height: geo.size.height)
          .frame(width: geo.size.width * split, alignment: .leading).clipped()      // the "before" side, up to the line
          Rectangle().fill(.white).frame(width: 2).shadow(radius: 2).offset(x: geo.size.width * split - 1)
        }
      }
    }
    .task(id: thumbs) {
      for thumb in thumbs {                                 // the first frame with someone in it
        guard let ui = UIImage(contentsOfFile: thumb.path), let cg = ui.cgImage,
              let cut = await Task.detached(priority: .utility, operation: { PersonCutout.onGround(cg) }).value else { continue }
        before = ui; after = UIImage(cgImage: cut)
        return
      }
    }
  }

  /// No video yet: a figure on a busy scene, and the same figure on blue.
  private func placeholder(cut: Bool) -> some View {
    ZStack {
      if cut { LinearGradient(colors: [Color(red: 0.25, green: 0.47, blue: 1), Color(red: 0.12, green: 0.27, blue: 0.85)], startPoint: .top, endPoint: .bottom) }
      else {
        LinearGradient(colors: [Color(red: 0.55, green: 0.66, blue: 0.62), Color(red: 0.38, green: 0.33, blue: 0.27)], startPoint: .top, endPoint: .bottom)
        Image(systemName: "sofa.fill").font(.system(size: 54)).foregroundStyle(.black.opacity(0.18)).offset(x: 34, y: 54)
        Image(systemName: "lamp.floor.fill").font(.system(size: 48)).foregroundStyle(.black.opacity(0.18)).offset(x: -46, y: 30)
      }
      Image(systemName: "person.fill").font(.system(size: 86)).foregroundStyle(cut ? .white : Color(white: 0.95)).offset(y: 30)
    }
  }
}

/// The person cut out of a picture with Vision (the card's picture; the video itself is cut out by the renderer).
enum PersonCutout {
  static let blue = CIColor(red: 0.18, green: 0.42, blue: 1)
  /// The person on blue; nil when there's no one in it.
  static func onGround(_ cg: CGImage) -> CGImage? {
    let img = CIImage(cgImage: cg), e = img.extent
    let ctx = CIContext()
    let scale = min(1, 720 / max(e.width, e.height))
    let small = img.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    let people = VNDetectHumanRectanglesRequest()
    let req = VNGeneratePersonSegmentationRequest()
    req.qualityLevel = .balanced
    req.outputPixelFormat = kCVPixelFormatType_OneComponent8
    do { try VNImageRequestHandler(ciImage: small, options: [.ciContext: ctx]).perform([people, req]) }
    catch { return nil }
    guard people.results?.contains(where: { $0.confidence >= 0.2 }) == true,
          let pb = req.results?.first?.pixelBuffer else { return nil }
    // Match the native renderer: segmentation alone can invent a foreground on flat-color footage.
    CVPixelBufferLockBaseAddress(pb, .readOnly)
    let coverage: Double
    if let bytes = CVPixelBufferGetBaseAddress(pb)?.assumingMemoryBound(to: UInt8.self) {
      let width = CVPixelBufferGetWidth(pb), height = CVPixelBufferGetHeight(pb), stride = CVPixelBufferGetBytesPerRow(pb)
      var foreground = 0
      for y in 0..<height { for x in 0..<width { if bytes[y * stride + x] >= 128 { foreground += 1 } } }
      coverage = Double(foreground) / Double(max(1, width * height))
    } else { coverage = 0 }
    CVPixelBufferUnlockBaseAddress(pb, .readOnly)
    guard coverage >= 0.005 else { return nil }
    let m = CIImage(cvPixelBuffer: pb)
    let mask = m.transformed(by: CGAffineTransform(scaleX: e.width / m.extent.width, y: e.height / m.extent.height))
    let ground = CIImage(color: blue).cropped(to: e)
    let out = img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: ground, kCIInputMaskImageKey: mask])
    return ctx.createCGImage(out, from: e)
  }
}

/// The same clip editor is opened from Explore's skill flow (`onApplied` set: the clips are already chosen and the
/// flow shows what's next) and from a clip's menu or badge in Media. Its previews use the original source, so a first
/// edit is never a prerequisite.
struct RemoveBackgroundSheet: View {
  @Bindable var library: ProjectLibrary
  @Environment(\.dismiss) private var dismiss
  private let initialClipIDs: Set<String>
  private let onApplied: ((Int) -> Void)?
  private var inFlow: Bool { onApplied != nil }

  enum Kind: String, CaseIterable, Identifiable {
    case color, blur, gradient, pattern, photo
    var id: String { rawValue }
    var title: String { switch self { case .color: "Color"; case .blur: "Blur"; case .gradient: "Gradient"; case .pattern: "Pattern"; case .photo: "Photo" } }
    var icon: String { switch self { case .color: "circle.fill"; case .blur: "drop.fill"; case .gradient: "circle.lefthalf.filled"; case .pattern: "square.grid.3x3.fill"; case .photo: "photo.fill" } }
  }
  private static let previewClip = "__background_preview_photo__"
  private static let patterns = ["grid", "dots", "lines", "paper", "triangles", "hatch", "newsprint"]

  @State private var target: String
  @State private var store: ProjectStore?
  @State private var initialized = false
  @State private var selectedIDs: Set<String>
  @State private var previewID = ""
  @State private var duration = 0.0
  @State private var frameSize = CGSize(width: 1080, height: 1920)
  @State private var sourceReady = false
  @State private var legacyBackground: ClipBackgroundSetting?
  @State private var originalControlsKey: String?
  @State private var at = 0.0

  @State private var kind = Kind.color
  @State private var color = Color(red: 0.18, green: 0.42, blue: 1)
  @State private var top = Color(red: 1, green: 0.48, blue: 0.35)
  @State private var middle = Color(red: 1, green: 0.8, blue: 0.5)
  @State private var bottom = Color(red: 0.48, green: 0.36, blue: 1)
  @State private var hasMiddle = false
  @State private var angle = 180.0
  @State private var pattern = "grid"
  @State private var patternGround = Color(red: 0.96, green: 0.94, blue: 0.9)
  @State private var photoItem: PhotosPickerItem?
  @State private var pickingFiles = false
  @State private var importingPhoto = false
  @State private var photo: Data?
  @State private var photoFile: URL?
  @State private var temporaryPhoto: URL? // Only this owned file may be deleted; project photos are never temporary.
  @State private var photoClipID: String?

  @State private var before: UIImage?
  @State private var after: UIImage?
  @State private var personFound: Bool?
  @State private var rendering = false
  @State private var split: CGFloat = 0.5
  @State private var requestedMotionKey: String?
  @State private var motionURL: URL?
  @State private var showingMotion = false
  @State private var renderingMotion = false
  @State private var applying = false
  @State private var progress = 0.0
  @State private var problem: String?
  @State private var notice: String?
  @State private var noticePreviewKey: String?

  init(library: ProjectLibrary, project: String? = nil, clipIDs: Set<String> = [], onApplied: ((Int) -> Void)? = nil) {
    self.library = library
    initialClipIDs = clipIDs
    self.onApplied = onApplied
    _target = State(initialValue: project ?? library.current.name)
    _selectedIDs = State(initialValue: clipIDs)
  }

  /// Originals only: a remade copy is changed by remaking its original.
  private var clips: [ImportedClip] { (store?.clips ?? []).filter { $0.kind != .audio && store?.remade[$0.id] == nil } }
  private var projectPhotos: [ImportedClip] { (store?.clips ?? []).filter { $0.kind == .photo } }
  private var previewClip: ImportedClip? { clips.first { $0.id == previewID } }
  private var selectedClips: [ImportedClip] { clips.filter { selectedIDs.contains($0.id) } }
  private var canApply: Bool { !selectedClips.isEmpty && !importingPhoto && !previewIsOriginal && (kind != .photo || photoFile != nil) }
  private var hasSavedBackground: Bool {
    selectedClips.contains { store?.remadeCopy($0.id, by: Skill.removeBackground.rawValue) != nil }
  }
  private func savedSetting(for id: String) -> ClipBackgroundSetting? { store?.clipBackgrounds[id] ?? legacyBackground }
  private var mixedSettings: Bool {
    Set(selectedClips.map { clip in
      guard let setting = savedSetting(for: clip.id), setting.isActive,
            let data = try? JSONSerialization.data(withJSONObject: setting.dictionary, options: [.sortedKeys]) else { return "original" }
      return String(decoding: data, as: UTF8.self)
    }).count > 1
  }

  var body: some View {
    VStack(spacing: 0) {
      if !inFlow {
        HStack {
          Text("Remove background").font(.headline).foregroundStyle(VA.text)
          Spacer()
          Button("Done") { dismiss() }.fontWeight(.semibold).foregroundStyle(VA.accent)
            .accessibilityIdentifier("background-done")
        }.padding(16).layoutPriority(1)
      }
      HStack(alignment: .top, spacing: 20) {
        ScrollView { VStack(alignment: .leading, spacing: 16) { preview(height: 450); actions; applyButton } }.frame(width: 360)
        ScrollView { VStack(alignment: .leading, spacing: 18) { clipPicker; backgroundPicker } }
      }.padding([.horizontal, .bottom], 16)
    }
    .background(VA.bg.ignoresSafeArea())
    .navigationTitle("Remove background").navigationBarTitleDisplayMode(.inline)
    .accessibilityIdentifier("remove-background-sheet")
    .onAppear {
      guard !initialized else { return }
      initialized = true
      loadProject(selection: initialClipIDs)
    }
    .task(id: "\(target)|\(previewID)") { await loadSource() }
    .onChange(of: photoItem) { _, item in Task { await loadPhoto(item) } }
    .onChange(of: previewKey) { _, key in clearMotion(); if key != noticePreviewKey { notice = nil } }
    .task(id: previewKey) {
      try? await Task.sleep(for: .milliseconds(before == nil ? 0 : 250))
      guard !Task.isCancelled else { return }
      await renderFrame()
    }
    .task(id: requestedMotionKey) {
      guard let key = requestedMotionKey else { return }
      await renderMotion(key: key)
    }
    .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.image]) { result in
      switch result {
      case .success(let url):
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do { try setImportedPhoto(Data(contentsOf: url)) }
        catch { problem = "Couldn't open the photo: \(error.localizedDescription)" }
      case .failure(let error): problem = error.localizedDescription
      }
    }
    .onDisappear { clearMotion(); clearTemporaryPhoto() }
  }

  @ViewBuilder private var clipPicker: some View {
    if inFlow { chosenClips } else { allClips }
  }

  /// In the skill flow the clips are chosen already: tap one to preview it.
  @ViewBuilder private var chosenClips: some View {
    if selectedClips.count > 1 {
      section("Previewing \(selectedClips.count) clips") {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(selectedClips) { clip in
              Button { choosePreview(clip.id) } label: {
                Color.clear.frame(width: 56, height: 72).overlay { MediaThumb(url: clip.file) }
                  .clipped().clipShape(RoundedRectangle(cornerRadius: 8))
                  .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(previewID == clip.id ? VA.gold : .clear, lineWidth: 3))
              }.buttonStyle(.plain).accessibilityLabel("Preview \(clip.file.lastPathComponent)")
                .accessibilityIdentifier("background-preview-\(clip.id)")
            }
          }.padding(.vertical, 3)
        }
        if mixedSettings {
          Text("These clips have different backgrounds. Apply gives them all the one you choose.")
            .font(.caption).foregroundStyle(VA.dim).accessibilityIdentifier("background-mixed-settings")
        }
      }
    }
  }

  private var allClips: some View {
    section("Clips") {
      HStack {
        Text("\(selectedClips.count) selected").font(.subheadline.weight(.medium)).foregroundStyle(VA.text)
          .accessibilityIdentifier("background-selection-count")
        Spacer()
        Button("Select all") {
          selectedIDs = Set(clips.map(\.id))
          if previewID.isEmpty { choosePreview(clips.first?.id ?? "") }
        }.disabled(clips.isEmpty || applying).accessibilityIdentifier("background-select-all")
      }
      if clips.isEmpty {
        Text("Add a video or photo to this project, then choose it here. Audio has no background to remove.")
          .font(.footnote).foregroundStyle(VA.dim)
      } else {
        ScrollView(.horizontal) {
          HStack(alignment: .top, spacing: 10) {
            ForEach(clips) { clip in
              VStack(spacing: 6) {
                Button { choosePreview(clip.id) } label: {
                  Color.clear.frame(width: 78, height: 96).overlay { MediaThumb(url: clip.file) }
                    .clipped().clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(previewID == clip.id ? VA.gold : .clear, lineWidth: 3))
                    .overlay(alignment: .bottomTrailing) {
                      if store?.clipBackgrounds[clip.id]?.isActive == true {
                        Image(systemName: "person.crop.rectangle.fill").font(.caption).foregroundStyle(.white)
                          .padding(5).background(.black.opacity(0.6), in: Circle()).padding(4)
                      }
                    }
                }.buttonStyle(.plain).accessibilityLabel("Preview \(clip.file.lastPathComponent)")
                  .accessibilityIdentifier("background-preview-\(clip.id)")
                Button { toggleSelection(clip.id) } label: {
                  HStack(spacing: 4) {
                    Image(systemName: selectedIDs.contains(clip.id) ? "checkmark.circle.fill" : "circle")
                      .foregroundStyle(selectedIDs.contains(clip.id) ? VA.gold : VA.dim)
                    Text(clip.file.deletingPathExtension().lastPathComponent).lineLimit(1).foregroundStyle(VA.text)
                  }.font(.caption).frame(width: 90).frame(minHeight: 32)
                }.buttonStyle(.plain).accessibilityLabel("\(selectedIDs.contains(clip.id) ? "Deselect" : "Select") \(clip.file.lastPathComponent)")
                  .accessibilityIdentifier("background-select-\(clip.id)")
              }
            }
          }.padding(.vertical, 3)
        }.disabled(applying)
        Text("Click a picture to preview its saved background. Check the clips to change together. Select all includes every video and photo above.")
          .font(.caption).foregroundStyle(VA.dim)
      }
      if mixedSettings {
        Text("These clips have different backgrounds. The controls show the previewed clip; Apply gives every selected clip the chosen background.")
          .font(.caption).foregroundStyle(VA.dim).accessibilityIdentifier("background-mixed-settings")
      }
    }
  }

  private func preview(height limit: CGFloat) -> some View {
    let ratio = frameSize.width / max(1, frameSize.height)
    let width = min(340, limit * ratio)
    return VStack(alignment: .leading, spacing: 10) {
      if let clip = previewClip {
        Text("Previewing: \(clip.file.lastPathComponent)").font(.caption.weight(.semibold)).foregroundStyle(VA.text)
          .lineLimit(2).accessibilityIdentifier("background-preview-target")
      }
      ZStack {
        VA.card
        if showingMotion, let motionURL { LoopingPreview(url: motionURL) }
        else if let before, let after { BeforeAfter(before: before, after: after, split: $split) }
        else if !previewID.isEmpty && problem == nil { ProgressView().tint(VA.dim) }
        else { Text("Choose a clip to preview.").font(.footnote).foregroundStyle(VA.dim).padding(20) }
        if rendering && before != nil && !showingMotion {
          ProgressView().tint(.white).padding(8).background(.black.opacity(0.4), in: Circle())
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(8)
        }
      }
      .frame(width: width, height: width / max(0.1, ratio))
      .clipShape(RoundedRectangle(cornerRadius: 16))
      .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(VA.ink.opacity(0.1)))
      .frame(maxWidth: .infinity)
      .accessibilityIdentifier("background-comparison-preview")
      if sourceReady {
        if previewClip?.kind == .video && duration > 0.1 {
          HStack(spacing: 10) {
            Image(systemName: "film").font(.caption).foregroundStyle(VA.dim)
            Slider(value: $at, in: 0...max(0.01, duration - 0.05)).tint(VA.gold)
              .accessibilityLabel("Preview time").accessibilityIdentifier("background-preview-time")
            Text(Self.seconds(at)).font(.footnote.monospacedDigit()).foregroundStyle(VA.text).frame(minWidth: 48, alignment: .trailing)
          }
        }
        HStack {
          Button {
            if showingMotion { showingMotion = false }
            else if motionURL != nil { showingMotion = true }
            else { requestedMotionKey = previewKey }
          } label: {
            if renderingMotion { Label("Preparing preview…", systemImage: "hourglass") }
            else { Label(showingMotion ? "Compare still" : "Play short preview", systemImage: showingMotion ? "square.split.2x1" : "play.circle") }
          }.font(.subheadline.weight(.semibold)).foregroundStyle(VA.accent)
            .disabled(renderingMotion || rendering || (kind == .photo && photoFile == nil))
            .accessibilityIdentifier("background-play-preview")
          if renderingMotion { ProgressView() }
        }
        Text(showingMotion ? "Muted preview of the new background, looping for up to 3 seconds." : "Drag the divider to compare the original and new background. This previews the source clip without captions or graphics.")
          .font(.caption).foregroundStyle(VA.dim)
      }
      if previewIsOriginal {
        Text("Original background. Choose a background to preview a new look.").font(.caption).foregroundStyle(VA.dim)
          .accessibilityIdentifier("background-original-preview")
      }
      if personFound == false {
        Label("No person found in this frame. Try a frame with a visible person. Frames without a person keep their original background.", systemImage: "person.crop.rectangle.badge.exclamationmark")
          .font(.caption).foregroundStyle(VA.dim).accessibilityIdentifier("background-no-person")
      }
    }
  }

  private var backgroundPicker: some View {
    section("Behind the person") {
      Text("Made for people in videos and photos. Your original media stays unchanged.")
        .font(.caption).foregroundStyle(VA.dim)
      HStack(spacing: 6) {
        ForEach(Kind.allCases) { option in
          Button { kind = option; originalControlsKey = nil } label: {
            VStack(spacing: 5) {
              Image(systemName: option.icon).font(.system(size: 17, weight: .semibold))
              Text(option.title).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }.foregroundStyle(kind == option ? .black : VA.text)
              .frame(maxWidth: .infinity).padding(.vertical, 10)
              .background(kind == option ? VA.gold : VA.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
          }.buttonStyle(.plain).accessibilityIdentifier("background-kind-\(option.rawValue)")
        }
      }
      switch kind {
      case .color:
        swatches([Color(red: 0.18, green: 0.42, blue: 1), Color(red: 0.1, green: 0.72, blue: 0.4), Color(red: 1, green: 0.36, blue: 0.62),
                  Color(red: 1, green: 0.8, blue: 0.1), .black, .white], selected: color) { color = $0 }
        colorRow("Color", $color)
      case .blur:
        Text("Keep the scene and softly blur it behind the person.").font(.footnote).foregroundStyle(VA.dim)
      case .gradient:
        HStack(spacing: 8) {
          ForEach(Array(Self.gradients.enumerated()), id: \.offset) { _, gradient in
            Button { top = gradient.0; bottom = gradient.1; hasMiddle = false; angle = 180; originalControlsKey = nil } label: {
              LinearGradient(colors: [gradient.0, gradient.1], startPoint: .top, endPoint: .bottom)
                .frame(width: 34, height: 34).clipShape(Circle()).overlay(Circle().strokeBorder(VA.ink.opacity(0.15)))
            }.buttonStyle(.plain)
          }
          Spacer(minLength: 0)
        }
        colorRow("First color", $top)
        Toggle("Middle color", isOn: $hasMiddle).font(.footnote).foregroundStyle(VA.text).tint(VA.gold)
        if hasMiddle { colorRow("Middle color", $middle) }
        colorRow("Last color", $bottom)
        HStack {
          Text("Angle").font(.footnote).foregroundStyle(VA.dim)
          Slider(value: $angle, in: 0...360, step: 1).tint(VA.gold)
          Text("\(Int(angle))°").font(.footnote.monospacedDigit()).foregroundStyle(VA.text).frame(width: 40)
        }
      case .pattern:
        Picker("Pattern", selection: $pattern) {
          ForEach(Self.patterns, id: \.self) { Text($0.capitalized).tag($0) }
        }.tint(VA.accent).accessibilityIdentifier("background-pattern")
        if pattern != "paper" && pattern != "newsprint" { colorRow("Color", $patternGround) }
      case .photo:
        if let photoFile, let image = UIImage(contentsOfFile: photoFile.path) {
          HStack {
            Image(uiImage: image).resizable().scaledToFill().frame(width: 48, height: 48).clipped().clipShape(RoundedRectangle(cornerRadius: 8))
            Text(photoClipID.flatMap { id in store?.clips.first { $0.id == id }?.file.lastPathComponent } ?? "New background photo")
              .font(.footnote).foregroundStyle(VA.text).lineLimit(2)
          }
        }
        HStack(spacing: 16) {
          if !projectPhotos.isEmpty {
            Menu {
              ForEach(projectPhotos) { clip in Button(clip.file.lastPathComponent) { chooseProjectPhoto(clip) } }
            } label: { Label("Project", systemImage: "photo.stack") }
              .accessibilityIdentifier("background-project-photo")
          }
          PhotosPicker(selection: $photoItem, matching: .images) { Label("Photos", systemImage: "photo.on.rectangle") }
            .accessibilityIdentifier("background-photos")
          Button { pickingFiles = true } label: { Label("Files", systemImage: "folder") }
            .accessibilityIdentifier("background-files")
        }.font(.subheadline.weight(.semibold)).tint(VA.accent).disabled(importingPhoto)
        if importingPhoto { ProgressView() }
        Text("Choose a project photo or import one. It fills the frame behind the person.").font(.caption).foregroundStyle(VA.dim)
      }
    }.disabled(applying)
  }

  @ViewBuilder private var actions: some View {
    if let problem { CopyableError(text: problem).accessibilityIdentifier("background-error") }
    if let notice { Text(notice).font(.footnote).foregroundStyle(VA.accent).accessibilityIdentifier("background-saved") }
    if hasSavedBackground {
      Button { restore() } label: {
        Label("Restore original background", systemImage: "arrow.uturn.backward")
          .font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
          .frame(maxWidth: .infinity).padding(.vertical, 12).background(VA.ink.opacity(0.08), in: Capsule())
      }.buttonStyle(.plain).disabled(applying).accessibilityIdentifier("background-restore")
    }
    Text("Apply makes a remade copy of each clip on your Mac and puts it in Media beside the original. Your video uses the copy wherever it used the original.")
      .font(.caption).foregroundStyle(VA.dim)
  }

  private var applyButton: some View {
    Button { Task { await apply() } } label: {
      HStack {
        if applying { ProgressView().tint(.black) }
        Text(applying ? "Making copies… \(Int((progress * 100).rounded()))%" : "Apply to \(selectedClips.count) \(selectedClips.count == 1 ? "clip" : "clips")")
      }.font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 14).background(VA.gold, in: Capsule())
    }.buttonStyle(.plain).disabled(applying || !canApply).opacity(canApply ? 1 : 0.5)
      .accessibilityIdentifier("background-apply")
  }

  static let gradients: [(Color, Color)] = [
    (Color(red: 1, green: 0.48, blue: 0.35), Color(red: 0.48, green: 0.36, blue: 1)),
    (Color(red: 0.2, green: 0.85, blue: 0.95), Color(red: 0.15, green: 0.3, blue: 0.85)),
    (Color(red: 1, green: 0.85, blue: 0.4), Color(red: 1, green: 0.4, blue: 0.55)),
    (Color(red: 0.12, green: 0.12, blue: 0.16), Color(red: 0.35, green: 0.2, blue: 0.5)),
  ]

  private func swatches(_ list: [Color], selected: Color, pick: @escaping (Color) -> Void) -> some View {
    HStack(spacing: 8) {
      ForEach(Array(list.enumerated()), id: \.offset) { _, swatch in
        Button { pick(swatch); originalControlsKey = nil } label: {
          Circle().fill(swatch).frame(width: 34, height: 34)
            .overlay(Circle().strokeBorder(swatch.hex == selected.hex ? VA.accent : VA.ink.opacity(0.15), lineWidth: swatch.hex == selected.hex ? 3 : 1))
        }.buttonStyle(.plain)
      }
      Spacer(minLength: 0)
    }
  }

  private func colorRow(_ label: String, _ value: Binding<Color>) -> some View {
    ColorPicker(selection: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0; originalControlsKey = nil }), supportsOpacity: false) {
      HStack { Text(label).foregroundStyle(VA.text); Text(value.wrappedValue.hex).font(.footnote.monospaced()).foregroundStyle(VA.dim); Spacer(minLength: 0) }
    }.frame(maxWidth: .infinity, alignment: .leading)
      .padding(10).background(VA.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
  }

  private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.caption.weight(.semibold)).foregroundStyle(VA.dim)
      content()
    }
  }

  static func seconds(_ seconds: Double) -> String { String(format: "%.1f s", seconds) }
  static func lightness(_ hex: String) -> Double {
    let value = Int(hex.dropFirst(), radix: 16) ?? 0
    return (0.2126 * Double(value >> 16 & 255) + 0.7152 * Double(value >> 8 & 255) + 0.0722 * Double(value & 255)) / 255
  }

  private func loadProject(selection: Set<String>) {
    clearMotion(); clearTemporaryPhoto()
    photo = nil; photoFile = nil; photoClipID = nil; photoItem = nil
    sourceReady = false; rendering = false; before = nil; after = nil; personFound = nil; problem = nil; notice = nil
    store = target == library.current.name ? library.current : ProjectStore(name: target)
    legacyBackground = nil
    if let store, let data = try? Data(contentsOf: store.editURL),
       let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
       let frame = (json["frames"] as? [[String: Any]])?.first(where: { $0["role"] as? String == "removeBackground" }),
       let encoded = try? JSONSerialization.data(withJSONObject: frame) {
      legacyBackground = try? JSONDecoder().decode(ClipBackgroundSetting.self, from: encoded)
    }
    let available = Set(clips.map(\.id))
    selectedIDs = selection.intersection(available)
    if selectedIDs.isEmpty, selection.isEmpty, let first = clips.first { selectedIDs = [first.id] }
    previewID = clips.first { selectedIDs.contains($0.id) }?.id ?? ""
    loadSavedSetting()
  }

  private func toggleSelection(_ id: String) {
    notice = nil
    if selectedIDs.contains(id) {
      selectedIDs.remove(id)
      if previewID == id { choosePreview(clips.first { selectedIDs.contains($0.id) }?.id ?? "") }
    } else {
      selectedIDs.insert(id)
      if previewID.isEmpty { choosePreview(id) }
    }
  }

  private func choosePreview(_ id: String) {
    if !id.isEmpty { selectedIDs.insert(id) }
    guard previewID != id else { return }
    sourceReady = false; rendering = false; before = nil; after = nil; personFound = nil; problem = nil; notice = nil
    previewID = id
    loadSavedSetting()
  }

  /// Restore controls from the previewed clip, including backgrounds set through a connected AI.
  private func loadSavedSetting() {
    clearTemporaryPhoto(); photo = nil; photoFile = nil; photoClipID = nil
    let setting = savedSetting(for: previewID)
    let saved = setting?.isActive == true ? setting!.backgroundPayload : ["kind": "color", "color": "#2f6bff"]
    kind = Kind(rawValue: saved["kind"] as? String ?? "color") ?? .color
    color = Color(css: saved["color"] as? String) ?? Color(red: 0.18, green: 0.42, blue: 1)
    let colors = saved["colors"] as? [String] ?? ["#ff7a59", "#7b5cff"]
    top = Color(css: colors.first) ?? .orange
    bottom = Color(css: colors.last) ?? .purple
    hasMiddle = colors.count > 2
    middle = Color(css: hasMiddle ? colors[1] : nil) ?? .yellow
    angle = (saved["angle"] as? NSNumber)?.doubleValue ?? 180
    pattern = saved["pattern"] as? String ?? "grid"
    patternGround = Color(css: saved["color"] as? String) ?? Color(red: 0.96, green: 0.94, blue: 0.9)
    if let id = saved["clip"] as? String, let clip = store?.clips.first(where: { $0.id == id && $0.kind == .photo }) {
      photoClipID = id; photoFile = clip.file
    }
    originalControlsKey = setting?.off == true ? controlsKey : nil
  }

  private func loadSource() async {
    guard let clip = previewClip, let store, let file = baseFile(clip.id) else { return }
    let identity = "\(target)|\(clip.id)"
    sourceReady = false
    let found: (size: CGSize, duration: Double)
    do { found = try await SkillRemake.info(clip, store: store, file: file, turn: turn(clip.id)) }
    catch {
      if !Task.isCancelled && identity == "\(target)|\(previewID)" { problem = "Couldn't read this clip: \(error.localizedDescription)" }
      return
    }
    guard !Task.isCancelled, identity == "\(target)|\(previewID)" else { return }
    duration = found.duration
    frameSize = found.size
    at = min(1.2, max(0, found.duration / 2))
    sourceReady = true
  }

  /// The version a clip is remade from: what the video uses now, minus an earlier background copy.
  private func base(_ id: String) -> String { store?.remakeBase(id, skill: Skill.removeBackground.rawValue) ?? id }
  private func baseFile(_ id: String) -> URL? { store?.sourceMedia[base(id)] }
  private func turn(_ id: String) -> Int { store?.turn(id, base: base(id)) ?? 0 }

  private var gradientColors: [String] { hasMiddle ? [top.hex, middle.hex, bottom.hex] : [top.hex, bottom.hex] }
  private var proposedSetting: [String: Any] {
    switch kind {
    case .color: return ["background": color.hex]
    case .blur: return ["background": "blur"]
    case .gradient: return ["background": "gradient:\(gradientColors.joined(separator: ","))@\(Int(angle))"]
    case .pattern:
      if pattern == "paper" || pattern == "newsprint" { return ["background": pattern] }
      return ["background": patternGround.hex, "pattern": pattern,
              "patternColor": Self.lightness(patternGround.hex) > 0.6 ? "rgba(0,0,0,0.28)" : "rgba(255,255,255,0.32)"]
    case .photo:
      return photoFile == nil ? [:] : ["background": "#000000", "image": Self.previewClip]
    }
  }

  private var controlsKey: String {
    let json = (try? JSONSerialization.data(withJSONObject: proposedSetting, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? ""
    return "\(json)|\(photoFile?.path ?? "")"
  }
  private var previewIsOriginal: Bool { originalControlsKey == controlsKey }
  private var previewSetting: [String: Any] { previewIsOriginal ? [:] : proposedSetting }

  private var previewKey: String {
    let json = (try? JSONSerialization.data(withJSONObject: previewSetting, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? ""
    return "\(target)|\(previewID)|\(sourceReady)|\(duration)|\(String(format: "%.2f", at))|\(json)|\(photoFile?.path ?? "")"
  }

  /// A minimal source edit deliberately omits project styling and captions. Both halves use the same crop and time.
  private func previewDocument(changed: Bool, longSide: Double = 720) throws -> EditDocument {
    guard let store else { throw PreviewFailure("Choose a project first.") }
    let scale = min(1, longSide / max(frameSize.width, frameSize.height, 1))
    let width = max(2, Int(frameSize.width * scale / 2) * 2), height = max(2, Int(frameSize.height * scale / 2) * 2)
    let backgrounds: [String: Any] = changed && !previewSetting.isEmpty ? [previewID: previewSetting] : [:]
    let json: [String: Any] = ["format": ["width": width, "height": height, "fps": 24],
                               "pieces": [["clip": previewID, "in": 0, "out": duration]], "clipBackgrounds": backgrounds]
    var doc = try store.editDocument(data: JSONSerialization.data(withJSONObject: json))
    doc.clips[previewID] = .init(rotate: turn(previewID))
    return doc
  }

  private var previewMedia: [String: URL] { drawMedia(previewID) }
  /// Files to draw `id` from: its base version, and the chosen background photo.
  private func drawMedia(_ id: String) -> [String: URL] {
    var media = store?.sourceMedia ?? [:]
    if let file = baseFile(id) { media[id] = file }
    if let photoFile { media[Self.previewClip] = photoFile }
    return media
  }

  private func renderFrame() async {
    guard sourceReady, previewClip != nil else { return }
    let key = previewKey
    rendering = true
    defer { if key == previewKey { rendering = false } }
    do {
      let plain = try previewDocument(changed: false), changed = try previewDocument(changed: true)
      let media = previewMedia, time = min(at, max(0, duration - 0.05))
      let (original, processed, found) = try await Renderer.offMain { () -> (CGImage, CGImage, Bool) in
        let before = try await Renderer(plain, media: media).frame(at: time)
        let after = try await Renderer(changed, media: media).frame(at: time)
        return (before, after, PersonCutout.onGround(before) != nil)
      }
      guard !Task.isCancelled, key == previewKey else { return }
      before = UIImage(cgImage: original); after = UIImage(cgImage: processed); personFound = found
    } catch {
      if !Task.isCancelled, key == previewKey { problem = "Couldn't show the preview: \(error.localizedDescription)" }
    }
  }

  private func renderMotion(key: String) async {
    guard sourceReady, key == previewKey else { return }
    renderingMotion = true
    let output = FileManager.default.temporaryDirectory.appendingPathComponent("bg-motion-\(UUID().uuidString).mp4")
    defer { if requestedMotionKey == key { renderingMotion = false } }
    do {
      let doc = try previewDocument(changed: true, longSide: 480), media = previewMedia
      var options = RenderOptions()
      options.audio = false
      options.from = max(0, min(at, duration - min(3, duration)))
      options.to = min(duration, options.from + 3)
      options.bitrate = 2_000_000
      let renderOptions = options
      _ = try await Renderer.offMain { try await Renderer(doc, media: media).render(to: output, options: renderOptions) }
      guard !Task.isCancelled, requestedMotionKey == key, key == previewKey else {
        try? FileManager.default.removeItem(at: output); return
      }
      motionURL = output; showingMotion = true
    } catch {
      try? FileManager.default.removeItem(at: output)
      if !Task.isCancelled, requestedMotionKey == key { problem = "Couldn't play the preview: \(error.localizedDescription)"; requestedMotionKey = nil; renderingMotion = false }
    }
  }

  private func clearMotion() {
    requestedMotionKey = nil; showingMotion = false; renderingMotion = false
    if let motionURL { try? FileManager.default.removeItem(at: motionURL) }
    motionURL = nil
  }

  private func clearTemporaryPhoto() {
    if let temporaryPhoto { try? FileManager.default.removeItem(at: temporaryPhoto) }
    temporaryPhoto = nil
  }

  private func chooseProjectPhoto(_ clip: ImportedClip) {
    clearTemporaryPhoto()
    photo = nil; photoFile = clip.file; photoClipID = clip.id; originalControlsKey = nil
  }

  private func loadPhoto(_ item: PhotosPickerItem?) async {
    guard let item else { return }
    importingPhoto = true
    let project = target
    defer { importingPhoto = false }
    do {
      guard let data = try await item.loadTransferable(type: Data.self) else { throw PreviewFailure("The photo couldn't be loaded.") }
      guard project == target, photoItem == item else { return }
      try setImportedPhoto(data)
    } catch { if project == target { problem = error.localizedDescription } }
  }

  private func setImportedPhoto(_ data: Data) throws {
    guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { throw PreviewFailure("Choose a supported photo.") }
    let scale = min(1, 2400 / max(image.size.width, image.size.height))
    let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
    let format = UIGraphicsImageRendererFormat(); format.scale = 1
    let prepared = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    guard let jpeg = prepared.jpegData(compressionQuality: 0.88)
    else { throw PreviewFailure("Couldn't prepare this photo.") }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("bg-preview-\(UUID().uuidString).jpg")
    try jpeg.write(to: file)
    clearTemporaryPhoto()
    photo = jpeg; photoFile = file; temporaryPhoto = file; photoClipID = nil; originalControlsKey = nil; problem = nil
  }

  /// Apply: a remade copy of each selected clip with the new background, used in the video in the clip's place.
  private func apply() async {
    guard let store, !selectedClips.isEmpty else { problem = "Select at least one clip."; return }
    let todo = selectedClips, setting = proposedSetting
    applying = true; problem = nil; notice = nil; progress = 0
    defer { applying = false }
    var made = 0
    for (i, clip) in todo.enumerated() {
      guard let file = baseFile(clip.id) else { continue }
      do {
        let found = try await SkillRemake.info(clip, store: store, file: file, turn: turn(clip.id))
        let url = try await SkillRemake.background(clip, kind: clip.kind, name: SkillRemake.name(file, suffix: "cutout"),
                                                   setting: setting, store: store, media: drawMedia(clip.id), turn: turn(clip.id),
                                                   size: found.size, duration: found.duration) { value in
          Task { @MainActor in progress = (Double(i) + value) / Double(todo.count) }
        }
        _ = try store.addRemade(url, from: clip.id, base: base(clip.id), skill: Skill.removeBackground.rawValue, drawn: true)
        made += 1
      } catch {
        problem = "Couldn't remake \(clip.file.lastPathComponent): \(error.localizedDescription)"
        break
      }
    }
    library.refresh()
    guard made > 0 else { return }
    if let onApplied { onApplied(made); return }
    notice = "Made \(made) remade \(made == 1 ? "clip" : "clips") with the new background. Your video uses \(made == 1 ? "it" : "them") now; the originals stay in Media."
    noticePreviewKey = previewKey
  }

  /// Back to the original: the video stops using the background copies.
  private func restore() {
    guard let store else { return }
    problem = nil; notice = nil
    do {
      for clip in selectedClips { try store.restore(clip.id, skill: Skill.removeBackground.rawValue) }
    } catch { problem = error.localizedDescription; return }
    library.refresh()
    notice = "Original background restored for the selected clips."
    noticePreviewKey = previewKey
  }

  private struct PreviewFailure: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
  }
}

/// Two pictures the same size, one over the other, split where you drag.
struct BeforeAfter: View {
  let before: UIImage
  let after: UIImage
  @Binding var split: CGFloat
  var body: some View {
    GeometryReader { geo in
      let w = geo.size.width, x = w * split
      ZStack(alignment: .leading) {
        Image(uiImage: after).resizable().scaledToFill().frame(width: w, height: geo.size.height).clipped()
        Image(uiImage: before).resizable().scaledToFill().frame(width: w, height: geo.size.height)
          .frame(width: x, alignment: .leading).clipped()
        Rectangle().fill(.white).frame(width: 2).shadow(color: .black.opacity(0.4), radius: 2).offset(x: x - 1)
        Image(systemName: "arrow.left.and.right").font(.system(size: 13, weight: .bold)).foregroundStyle(.black)
          .frame(width: 34, height: 34).background(.white, in: Circle()).shadow(radius: 3)
          .offset(x: x - 17)
        tag("Before").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(10)
        tag("After").frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(10)
      }
      .contentShape(Rectangle())
      .gesture(DragGesture(minimumDistance: 0).onChanged { g in split = min(1, max(0, g.location.x / max(1, w))) })
    }
  }
  private func tag(_ s: String) -> some View {
    Text(s).font(.caption2.weight(.bold)).foregroundStyle(.white).padding(.horizontal, 8).padding(.vertical, 4).background(.black.opacity(0.5), in: Capsule())
  }
}
