// The timeline editor's Cover: a tile just before the first clip shows the video's cover (a pencil and "Cover" over
// it) and opens the cover editor, a full screen over the timeline: ✕ and Save at the top, the cover on a canvas in
// the video's shape, the open tab's panel and the tabs. Select: slide the whole cut's filmstrip under the line fixed
// in the middle and the canvas follows; letting go makes that frame the cover's; Upload, at the strip's start, puts a
// photo from the library in its place (Apple's photo picker: no Photos permission). Under the canvas, from the first
// change: the cover's own Undo and Redo, Layers (what's in front, TimelineCoverLayers) and Compare (hold it to see
// the frame alone). Pinch and drag the canvas to look closer (nothing changes). Save draws the cover at the video's
// size and keeps it as the video's (VideoCover), straight back to the editor: it isn't a step of the editor's undo,
// and the editor's Discard doesn't take it back. ✕ with changes asks first; Leave keeps them for next time (without
// their undo steps). Text (TimelineCoverText): texts typed in place over the cover. Stickers (TimelineCoverStickers):
// graphics from the library, by collection and searched, onto the cover. Add photo (TimelineCoverPhoto): photos from
// the library on the cover, with their own tools.
//
// The frame is the cut's footage as the editor's preview draws it (framed, graded, its Remove BG), without the AI's
// captions and graphics: the preview doesn't draw those, and a cover has words of its own (the default cover's are
// what's said first, which the captions would say again).
import SwiftUI
import AVFoundation
import PhotosUI
import UniformTypeIdentifiers
import VideoAgentCore

/// Quick vibrant background color schemes for cover thumbnails (solid & gradient PNG backdrops).
struct CoverBackgroundPreset: Identifiable, Equatable {
  let id: String
  let name: String
  let topHex: String
  let bottomHex: String

  static let all: [CoverBackgroundPreset] = [
    CoverBackgroundPreset(id: "cotton-pink", name: "Cotton Candy Pink", topHex: "#FF6B9D", bottomHex: "#FF99B8"),
    CoverBackgroundPreset(id: "yellow-pop", name: "Yellow Pop", topHex: "#FFD60A", bottomHex: "#FF9F1C"),
    CoverBackgroundPreset(id: "midnight", name: "Midnight", topHex: "#0B1224", bottomHex: "#1E3A5F"),
    CoverBackgroundPreset(id: "sunset", name: "Sunset", topHex: "#FF512F", bottomHex: "#F09819"),
    CoverBackgroundPreset(id: "crimson", name: "Crimson", topHex: "#8E0E00", bottomHex: "#1F1C18"),
    CoverBackgroundPreset(id: "teal", name: "Studio Teal", topHex: "#0F2027", bottomHex: "#2C5364"),
    CoverBackgroundPreset(id: "violet", name: "Violet Pop", topHex: "#4A00E0", bottomHex: "#8E2DE2"),
    CoverBackgroundPreset(id: "emerald", name: "Emerald", topHex: "#0B3B2E", bottomHex: "#145A32"),
    CoverBackgroundPreset(id: "slate", name: "Charcoal", topHex: "#1E1F26", bottomHex: "#2D3142"),
    CoverBackgroundPreset(id: "clean", name: "Clean White", topHex: "#F8FAFC", bottomHex: "#CBD5E1"),
  ]

  /// The name this scheme's picture keeps in the project's media, before the number adoptData adds
  /// ("cover-bg-teal-1920x1080-1"): one per scheme and frame size, so picking it again finds the photo already there.
  func clipPrefix(size: CGSize) -> String {
    "cover-bg-\(id)-\(Int(size.width.rounded()))x\(Int(size.height.rounded()))"
  }

  var topColor: Color { Color(uiColor: Self.uiColor(topHex)) }
  var bottomColor: Color { Color(uiColor: Self.uiColor(bottomHex)) }

  static func uiColor(_ hex: String) -> UIColor {
    let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    var val: UInt64 = 0
    Scanner(string: cleaned).scanHexInt64(&val)
    let r = CGFloat((val >> 16) & 0xFF) / 255
    let g = CGFloat((val >> 8) & 0xFF) / 255
    let b = CGFloat(val & 0xFF) / 255
    return UIColor(red: r, green: g, blue: b, alpha: 1)
  }

  /// Renders the diagonal gradient backdrop into PNG bytes matching the video's aspect ratio.
  func renderPNG(size: CGSize) -> Data? {
    let maxSide: CGFloat = 1920
    let rawW = max(64, size.width.isFinite ? size.width : 1280)
    let rawH = max(64, size.height.isFinite ? size.height : 720)
    let scale = min(1, maxSide / max(rawW, rawH))
    let outSize = CGSize(width: max(64, (rawW * scale).rounded()), height: max(64, (rawH * scale).rounded()))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(size: outSize, format: format)
    let img = renderer.image { ctx in
      let cg = ctx.cgContext
      let colors = [Self.uiColor(topHex).cgColor, Self.uiColor(bottomHex).cgColor] as CFArray
      if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
        cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: outSize.width, y: outSize.height), options: [])
      }
    }
    return img.pngData()
  }
}

/// PNG file document for saving a cover thumbnail directly to Finder or Files.
struct CoverPNGFile: FileDocument {
  static var readableContentTypes: [UTType] { [.png] }
  let data: Data
  init(data: Data) { self.data = data }
  init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// The video's cover as its picture (Home, Videos, the Mac, its newest version, the render card): loaded small, off
/// the main thread, and again whenever it's drawn again.
struct CoverPicture: View {
  let url: URL
  @State private var image: UIImage?
  var body: some View {
    Rectangle().fill(VA.ink.opacity(0.08))
      .overlay { if let image { Image(uiImage: image).resizable().scaledToFill().allowsHitTesting(false) } }
      .clipped()
      .contentShape(Rectangle())
      .task(id: "\(url.path)|\(VideoCover.modified(url).timeIntervalSince1970)") { image = await VideoCover.small(url) }
      .accessibilityIdentifier("cover.picture")
  }
}

/// The cover editor.
struct CoverEditor: View {
  let editor: TimelineEditorModel
  let close: (_ saved: Bool) -> Void
  @State private var model: CoverEditorModel
  /// ✕ with changes: the Leave card.
  @State private var leaving = false
  /// Looking closer (view only): the canvas's zoom and where it's been dragged, and where each gesture started.
  @State private var zoom: CGFloat = 1
  @State private var zoomFrom: CGFloat?
  @State private var pan: CGSize = .zero
  @State private var panFrom: CGSize?
  /// Upload's pick from the photo library.
  @State private var upload: PhotosPickerItem?
  @State private var showFinderImport = false
  @State private var finderImportMode: FinderCoverImportMode = .backdrop
  @State private var exportedPNG: CoverPNGFile?
  @State private var exportingPNG = false
  @State private var safeZone: CoverSafeZone = .off

  private enum CoverSafeZone: String, CaseIterable {
    case off = "Off"
    case home3x4 = "Home 3:4"
    case socialHUD = "Social 9:16"
    case square1x1 = "1:1 Grid"
  }

  private enum FinderCoverImportMode: Sendable { case backdrop, layerPhoto, replacePhoto(String) }

  init(editor: TimelineEditorModel, close: @escaping (_ saved: Bool) -> Void) {
    self.editor = editor
    self.close = close
    _model = State(initialValue: CoverEditorModel(editor: editor))
  }

  var body: some View {
    coverLayout
      .disabled(model.saving)                                // the cover stays as it is while Save draws it
      .background(VA.bg.ignoresSafeArea())
      .background { coverShortcuts }
      .overlay {
        if leaving {
          CoverLeaveCard(leave: { model.leave(); leaving = false; close(false) }, cancel: { leaving = false })
            .transition(.opacity)
        }
      }
      .animation(.easeOut(duration: 0.2), value: leaving)
      .preferredColorScheme(.dark)
      .onChange(of: model.tab) { zoom = 1; pan = .zero }
      .onChange(of: upload) { _, item in handlePhotoPick(item) }
      .alert("Couldn't save the cover", isPresented: Binding(get: { model.problem != nil }, set: { if !$0 { model.problem = nil } })) {
        Button("OK", role: .cancel) {}
      } message: { Text(model.problem ?? "") }
      .fileExporter(
        isPresented: Binding(get: { exportedPNG != nil }, set: { if !$0 { exportedPNG = nil } }),
        document: exportedPNG,
        contentType: .png,
        defaultFilename: "\(editor.store.title)-Cover"
      ) { result in
        if case .success = result { model.show("Saved cover PNG") }
        exportedPNG = nil
      }
      .fileImporter(isPresented: $showFinderImport, allowedContentTypes: [.image]) { handleFinderImport($0) }
      .onDisappear { model.player.pause(); model.player.replaceCurrentItem(with: nil) }
  }

  private var coverLayout: some View {
    GeometryReader { geo in
      let wideLayout = geo.size.width > geo.size.height && geo.size.width >= 760
      VStack(spacing: 0) {
        topBar.zIndex(2)
        if wideLayout {
          HStack(spacing: 0) {
            stage
              .frame(maxWidth: .infinity, maxHeight: .infinity)
              .zIndex(1)
            Rectangle().fill(VA.line).frame(width: 1)
            VStack(spacing: 0) {
              tabBar.background(MacTheme.headerBg)
              Rectangle().fill(VA.line).frame(height: 1)
              panel
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(MacTheme.panelBg)
            }
            .frame(width: min(400, max(320, geo.size.width * 0.34)))
            .zIndex(2)
          }
        } else {
          stage.zIndex(1)
          panel.background(VA.bg).zIndex(2)
          if !model.typingText {
            tabBar.background(VA.bg).zIndex(2)
          }
        }
      }
    }
  }

  private var coverShortcuts: some View {
    Group {
      Button("") { model.undoLast() }.keyboardShortcut("z", modifiers: .command)
      Button("") { model.redoLast() }.keyboardShortcut("z", modifiers: [.command, .shift])
      Button("") {
        if model.changed { leaving = true } else { close(false) }
      }.keyboardShortcut(.escape, modifiers: [])
    }
    .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
  }

  /// Upload's pick: the photo becomes the cover's picture.
  private func handlePhotoPick(_ item: PhotosPickerItem?) {
    guard let item else { return }
    upload = nil
    Task {
      guard let data = try? await item.loadTransferable(type: Data.self) else { return }
      let ext = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
      await model.upload(data, ext: ext)
    }
  }

  private func handleFinderImport(_ result: Result<URL, Error>) {
    let mode = finderImportMode
    guard case .success(let url) = result else { return }
    Task {
      let loaded: (data: Data, ext: String)? = await Task.detached(priority: .userInitiated) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return nil }
        let ext = url.pathExtension.isEmpty ? "jpg" : url.pathExtension.lowercased()
        return (data, ext)
      }.value
      guard let loaded else { return }
      switch mode {
      case .backdrop: await model.upload(loaded.data, ext: loaded.ext)
      case .layerPhoto: model.addPhoto(loaded.data, ext: loaded.ext)
      case .replacePhoto(let id): model.replacePhoto(loaded.data, ext: loaded.ext, in: id)
      }
    }
  }

  private var topBar: some View {
    HStack {
      Button { if model.changed { leaving = true } else { close(false) } } label: {
        Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(VA.text)
          .frame(width: 34, height: 34).background(VA.card, in: Circle())
          .frame(width: 44, height: 44)
      }
      .accessibilityLabel("Close")
      .accessibilityIdentifier("cover.close")
      Spacer()
      HStack(spacing: 8) {
        Menu {
          ForEach(CoverSafeZone.allCases, id: \.self) { zone in
            Button {
              safeZone = zone
            } label: {
              if safeZone == zone { Label(zone.rawValue, systemImage: "checkmark") }
              else { Text(zone.rawValue) }
            }
          }
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "viewfinder").font(.system(size: 13, weight: .semibold))
            if safeZone != .off { Text(safeZone.rawValue).font(.caption2.weight(.semibold)).lineLimit(1) }
          }
          .foregroundStyle(safeZone == .off ? VA.text : .black)
          .padding(.horizontal, safeZone == .off ? 9 : 10).frame(height: 34)
          .background(safeZone == .off ? VA.card : VA.gold, in: Capsule())
        }
        .accessibilityLabel("Safe zone overlay")
        .accessibilityValue(safeZone.rawValue)
        .accessibilityIdentifier("cover.safeZone")

        Menu {
          Button {
            Task {
              exportingPNG = true
              defer { exportingPNG = false }
              if let data = await model.exportPNGData() {
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cover-\(UUID().uuidString).png")
                do {
                  try data.write(to: tmp, options: .atomic)
                  defer { try? FileManager.default.removeItem(at: tmp) }
                  try await Exporter.shared.saveToPhotos(tmp, photo: true, kept: "Your cover is still in VidAgent.")
                  model.show("Saved cover to Photos")
                } catch {
                  model.problem = error.localizedDescription
                }
              } else {
                model.problem = "The cover PNG couldn't be rendered. Try again."
              }
            }
          } label: {
            Label("Save to Photos", systemImage: "photo.badge.arrow.down")
          }
          Button {
            Task {
              exportingPNG = true
              defer { exportingPNG = false }
              if let data = await model.exportPNGData() {
                exportedPNG = CoverPNGFile(data: data)
              } else {
                model.problem = "The cover PNG couldn't be rendered. Try again."
              }
            }
          } label: {
            Label("Export PNG file", systemImage: "square.and.arrow.up")
          }
          Divider()
          Button(role: .destructive) {
            Task {
              await editor.resetCoverToAuto()
              close(true)
            }
          } label: {
            Label("Reset to auto cover", systemImage: "arrow.counterclockwise")
          }
        } label: {
          Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).foregroundStyle(VA.text)
            .frame(width: 34, height: 34).background(VA.card, in: Circle())
        }
        .disabled(model.saving || model.cutting || exportingPNG)
        .accessibilityLabel("More cover options")
        .accessibilityIdentifier("cover.more")

        Button { Task { if await model.save() { close(true) } } } label: {
          Text("Save").font(.subheadline.weight(.semibold)).foregroundStyle(.black)
            .padding(.horizontal, 14).padding(.vertical, 7).background(VA.gold, in: RoundedRectangle(cornerRadius: 7))
        }
        .disabled(model.saving || model.cutting)          // Remove BG still working: wait for it
        .accessibilityIdentifier("cover.save")
      }
    }
    .padding(.horizontal, 8)
  }

  /// The canvas's place: the cover, which pinches and drags to look closer, with the Undo, Redo and Compare row
  /// over its bottom from the first change.
  private var stage: some View {
    GeometryReader { geo in
      let maxPanX = max(80, geo.size.width * 0.55 * zoom)
      let maxPanY = max(80, geo.size.height * 0.55 * zoom)
      let showControls = model.hasCanvasControls
      canvas
        .scaleEffect(zoom)
        .offset(pan)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .contentShape(Rectangle())
        // a gesture on the selected layer (its own, higher priority) wins over looking closer
        .gesture(SimultaneousGesture(
          DragGesture(minimumDistance: 4)
            .onChanged { v in
              let from = panFrom ?? pan
              if panFrom == nil { panFrom = from }
              let rawW = from.width + v.translation.width
              let rawH = from.height + v.translation.height
              pan = CGSize(width: min(maxPanX, max(-maxPanX, rawW)), height: min(maxPanY, max(-maxPanY, rawH)))
            }
            .onEnded { _ in panFrom = nil },
          MagnifyGesture()
            .onChanged { v in
              let from = zoomFrom ?? zoom
              if zoomFrom == nil { zoomFrom = from }
              zoom = min(3, max(0.66, from * v.magnification))
            }
            .onEnded { _ in zoomFrom = nil }
        ))
        .onTapGesture(count: 2) {
          withAnimation(.easeOut(duration: 0.18)) { zoom = 1; pan = .zero }
        }
        .onTapGesture { model.select(nil) }              // a tap beside the cover deselects too
        .overlay(alignment: .bottom) { if showControls { row } }
        // Layers: the list over the cover's right side, from its top to just above the row
        .overlay(alignment: .topTrailing) {
          if showControls, model.layersOpen {
            CoverLayerList(model: model, editor: editor)
              .padding(.top, 12).padding(.trailing, 12).padding(.bottom, 58)
              .transition(.opacity)
          }
        }
        .animation(.easeOut(duration: 0.15), value: model.layersOpen)
        .overlay(alignment: .top) {
          if let notice = model.notice {
            Text(notice).font(.footnote.weight(.medium)).foregroundStyle(.white)
              .padding(.horizontal, 12).padding(.vertical, 7)
              .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 8))
              .padding(.top, 16)
              .transition(.opacity)
              .accessibilityIdentifier("cover.notice")
          }
        }
        .animation(.easeOut(duration: 0.2), value: model.notice)
    }
  }

  @ViewBuilder private var safeZoneOverlay: some View {
    if safeZone != .off {
      GeometryReader { g in
        let w = g.size.width, h = g.size.height
        ZStack {
          switch safeZone {
          case .off: EmptyView()
          case .home3x4:
            let boxH = min(h, w * 4.0 / 3.0)
            let insetY = max(0, (h - boxH) / 2)
            VStack(spacing: 0) {
              Color.black.opacity(0.45).frame(height: insetY)
              Rectangle().strokeBorder(VA.gold.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
              Color.black.opacity(0.45).frame(height: insetY)
            }
          case .square1x1:
            let side = min(w, h)
            let insetX = max(0, (w - side) / 2)
            let insetY = max(0, (h - side) / 2)
            ZStack {
              Color.black.opacity(0.42).mask {
                Rectangle().overlay {
                  Rectangle().frame(width: side, height: side).blendMode(.destinationOut)
                }.compositingGroup()
              }
              Rectangle().strokeBorder(VA.gold.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .frame(width: side, height: side)
            }
            .padding(.horizontal, insetX > 0 ? 0 : 0)
            .padding(.vertical, insetY > 0 ? 0 : 0)
          case .socialHUD:
            VStack(spacing: 0) {
              Color.black.opacity(0.35).frame(height: h * 0.13)
              HStack(spacing: 0) {
                Rectangle().strokeBorder(VA.gold.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                Color.black.opacity(0.38).frame(width: w * 0.18)
              }
              Color.black.opacity(0.45).frame(height: h * 0.24)
            }
          }
        }
      }
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    }
  }

  /// The cover in the video's shape: the frame (the editor's preview, played here on its own player) or the uploaded
  /// photo, and what's on it (none while Compare is held).
  private var canvas: some View {
    Color.black
      .aspectRatio(editor.aspect, contentMode: .fit)
      .overlay { PlayerLayerView(player: model.player) }
      .overlay {
        if let picture = model.picture { Image(uiImage: picture).resizable().scaledToFill() }
        else if let photo = editor.photo(at: model.time) { Image(uiImage: photo).resizable().scaledToFill() }
      }
      .overlay { if !model.comparing { CoverLayersView(model: model, frame: editor.frameSize) } }
      .overlay { safeZoneOverlay }
      .clipped()
      .overlay { if !model.comparing { CoverLayersView(model: model, frame: editor.frameSize, box: true) } }
      .contentShape(Rectangle())
      .onTapGesture { model.select(nil) }                // a tap off what's on it: nothing selected
      .overlay { if model.saving || model.cutting { ProgressView().controlSize(.large).tint(.white) } }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Cover")
      .accessibilityValue([model.picture != nil ? "a photo from your library" : "", zoom != 1 ? "looking closer" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
      .accessibilityIdentifier("cover.canvas")
  }
//  / Compare: held, the frame alone; let go, everything back (no step). VoiceOver can't hold: a double tap turns it on
// / and off. (UI tests, -coverCompareTaps: a tap does that too, so the
  /// frame alone can be checked.)
  @ViewBuilder private var compare: some View {
    let icon = Image(systemName: "square.split.2x1").frame(width: 44, height: 40).contentShape(Rectangle())
    Group {
      if Self.compareTaps {
        icon.onTapGesture { model.comparing.toggle() }
      } else {
        icon.onLongPressGesture(minimumDuration: .infinity, maximumDistance: .infinity, pressing: { model.comparing = $0 }, perform: {})
      }
    }
    .accessibilityElement()
    .accessibilityLabel("Compare")
    .accessibilityValue(model.comparing ? "The frame alone" : "Everything on the cover")
    .accessibilityHint("Hold to see the frame without what's on it")
    .accessibilityAddTraits(.isButton)
    .accessibilityAction { model.comparing.toggle() }
    .accessibilityIdentifier("cover.compare")
  }

  #if DEBUG
  static let compareTaps = ProcessInfo.processInfo.arguments.contains("-coverCompareTaps")
  #else
  static let compareTaps = false
  #endif

  /// Undo and Redo (the cover's own steps), Layers and Compare, along the canvas's bottom.
  private var row: some View {
    HStack(spacing: 2) {
      Button { model.undoLast() } label: { Image(systemName: "arrow.uturn.backward").frame(width: 40, height: 40) }
        .disabled(model.undo.isEmpty)
        .accessibilityLabel("Undo")
        .accessibilityIdentifier("cover.undo")
      Button { model.redoLast() } label: { Image(systemName: "arrow.uturn.forward").frame(width: 40, height: 40) }
        .disabled(model.redo.isEmpty)
        .accessibilityLabel("Redo")
        .accessibilityIdentifier("cover.redo")
      Spacer()
      Button { model.layersOpen.toggle() } label: {
        Image(systemName: "square.3.layers.3d").frame(width: 44, height: 40).foregroundStyle(model.layersOpen ? VA.gold : .white)
      }
      .accessibilityLabel("Layers")
      .accessibilityAddTraits(model.layersOpen ? .isSelected : [])
      .accessibilityIdentifier("cover.layersToggle")
      compare
    }
    .font(.system(size: 17, weight: .medium))
    .foregroundStyle(.white)
    .shadow(color: .black.opacity(0.6), radius: 2)
    .padding(.horizontal, 14)
  }

  @ViewBuilder private var panel: some View {
    if model.textTools, model.selectedText != nil {
      CoverTextTools(model: model)
    } else if model.selectedLayer?.kind == .photo {
      CoverPhotoTools(model: model, replaceFromFinder: { id in finderImportMode = .replacePhoto(id); showFinderImport = true })
    } else if model.stickerTools, model.selectedLayer?.kind == .sticker {
      CoverPhotoTools(model: model, sticker: true)
    } else if model.stickerTools, model.selectedLayer?.kind == .shape {
      CoverShapeTools(model: model, frame: editor.frameSize).frame(height: 300)
    } else {
      tabPanel
    }
  }

  @ViewBuilder private var tabPanel: some View {
    switch model.tab {
    case .text:
      CoverTextPanel(model: model)
        .frame(height: nil)
    case .stickers:
      StickersPanel(shapes: ShapeShelf(add: { model.addShape($0) }, selected: { model.selectedShapeTile }, recolor: { model.recolorShape($0) },
                                       tiles: CoverEditorModel.shapeTiles, idPrefix: "cover.shape")).frame(height: nil)
    case .select:
      VStack(spacing: 14) {
        HStack(spacing: 10) {
          PhotosPicker(selection: $upload, matching: .images) {
            VStack(spacing: 5) {
              Image(systemName: "plus").font(.system(size: 18, weight: .semibold))
              Text("Upload").font(.caption2.weight(.medium))
            }
            .foregroundStyle(VA.text)
            .frame(width: 60, height: 64)
            .background(VA.card, in: RoundedRectangle(cornerRadius: 8))
          }
          .accessibilityLabel("Upload a photo")
          .accessibilityIdentifier("cover.upload")
          CoverStrip(editor: editor, time: model.time, scrub: { model.scrub(to: $0) }, letGo: { model.letGo() }) {
            EmptyView()
          }
          .frame(height: 64)
          .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .padding(.horizontal, 14)
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            if model.cover.picture != nil {
              Button { model.useVideoFrame() } label: {
                HStack(spacing: 4) {
                  Image(systemName: "film").font(.system(size: 11, weight: .medium))
                  Text("Video frame").font(.caption2.weight(.semibold))
                }
                .foregroundStyle(VA.text)
                .padding(.horizontal, 10).frame(height: 28)
                .background(VA.card, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
              }
              .buttonStyle(.plain)
            }
            Button { finderImportMode = .backdrop; showFinderImport = true } label: {
              HStack(spacing: 4) {
                Image(systemName: "folder").font(.system(size: 11, weight: .medium))
                Text("From Files…").font(.caption2.weight(.semibold))
              }
              .foregroundStyle(VA.text)
              .padding(.horizontal, 10).frame(height: 28)
              .background(VA.card, in: RoundedRectangle(cornerRadius: 6))
              .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Choose a cover background image from files")
            Button { Task { await model.addFramePhoto() } } label: {
              HStack(spacing: 4) {
                Image(systemName: "person.and.background.dotted").font(.system(size: 11, weight: .medium))
                Text("Cutout subject").font(.caption2.weight(.semibold))
              }
              .foregroundStyle(VA.text)
              .padding(.horizontal, 10).frame(height: 28)
              .background(VA.card, in: RoundedRectangle(cornerRadius: 6))
              .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Add this video frame as a photo layer, then Remove BG to cut it out")
            .accessibilityIdentifier("cover.frameAsPhoto")
            ForEach(CoverBackgroundPreset.all) { preset in
              Button { model.applyBackgroundPreset(preset) } label: {
                LinearGradient(colors: [preset.topColor, preset.bottomColor], startPoint: .topLeading, endPoint: .bottomTrailing)
                  .frame(width: 28, height: 28)
                  .clipShape(RoundedRectangle(cornerRadius: 6))
                  .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
              }
              .buttonStyle(.plain)
              .accessibilityLabel("\(preset.name) background")
              .help("\(preset.name) background")
            }
          }
          .padding(.horizontal, 14)
        }
        Text("Slide to select · or pick a background color scheme").font(.footnote).foregroundStyle(VA.dim)
      }
      .padding(.top, 16).padding(.bottom, 14)
    }
  }

  private var tabBar: some View {
    HStack(spacing: 0) {
      ForEach(CoverEditorModel.Tab.allCases, id: \.self) { t in
        let open = model.tab == t && model.selectedLayer?.kind != .photo
        Button {
          if model.selectedLayer?.kind == .photo { model.select(nil) }
          model.tab = t
          model.textTools = false                          // a tab gives the text's or sticker's tools way
          model.stickerTools = false
        } label: {
          VStack(spacing: 6) {
            Image(systemName: t.icon).font(.system(size: 20))
            if open { Capsule().fill(VA.gold).frame(width: 20, height: 3) } else { Text(t.title).font(.caption2) }
          }
          .foregroundStyle(open ? VA.text : VA.dim)
          .frame(maxWidth: .infinity, minHeight: 52)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t.title)
        .accessibilityAddTraits(open ? .isSelected : [])
        .accessibilityIdentifier("cover.tab." + t.rawValue)
      }
      // Add photo: Apple's photo picker (and direct Finder import on Mac Desktop)
      Button { finderImportMode = .layerPhoto; showFinderImport = true } label: {
        VStack(spacing: 6) {
          Image(systemName: "photo.badge.plus").font(.system(size: 20))
          Text("Add photo").font(.caption2)
        }
        .accessibilityHidden(true)
        .foregroundStyle(VA.dim)
        .frame(maxWidth: .infinity, minHeight: 52)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Add photo")
      .accessibilityIdentifier("cover.tab.photo")
      .help("Add an image layer from files (supports Auto Cutout)")
    }
    .padding(.horizontal, 8).padding(.bottom, 2)
  }
}

/// The card ✕ shows when the cover changed: Leave keeps the changes for next time (the video's cover is still the saved
/// one until Save), Cancel stays.
struct CoverLeaveCard: View {
  let leave: () -> Void
  let cancel: () -> Void

  var body: some View {
    ZStack {
      Color.black.opacity(0.4).ignoresSafeArea()
      VStack(spacing: 12) {
        Text("Leave the cover?").font(.headline).foregroundStyle(.black)
        Text("Your changes stay here for next time. Save makes them the video's cover.")
          .font(.subheadline).foregroundStyle(Color(white: 0.35)).multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
        Button(action: leave) {
          Text("Leave").font(.body.weight(.semibold)).foregroundStyle(.black)
            .frame(maxWidth: .infinity, minHeight: 44).background(VA.gold, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("cover.leave")
        Button(action: cancel) {
          Text("Cancel").font(.body.weight(.semibold)).foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("cover.leaveCancel")
      }
      .padding(.horizontal, 22).padding(.top, 22).padding(.bottom, 10)
      .frame(maxWidth: 300)
      .background(.white, in: RoundedRectangle(cornerRadius: 20))
      .accessibilityElement(children: .contain)
      .accessibilityAddTraits(.isModal)
    }
  }
}

/// Select's filmstrip: the whole cut under a white line fixed in the middle; slide it to pick the frame. `upload`
/// sits at its start and scrolls with it.
struct CoverStrip<Upload: View>: View {
  let editor: TimelineEditorModel
  let time: Double
  let scrub: (Double) -> Void
  let letGo: () -> Void
  @ViewBuilder let upload: () -> Upload
  @State private var from: Double?
  /// A tile a second.
  private let pps: CGFloat = 40
  private let tile: CGFloat = 40

  var body: some View {
    GeometryReader { g in
      let mid = g.size.width / 2, h = g.size.height, starts = editor.cut.starts
      ZStack(alignment: .topLeading) {
        ZStack(alignment: .topLeading) {
          ForEach(Array(editor.cut.pieces.enumerated()), id: \.offset) { i, p in
            piece(p, x: mid + (starts[i] - time) * pps, height: h, screen: g.size.width)
          }
          RoundedRectangle(cornerRadius: 3).strokeBorder(.white.opacity(0.9), lineWidth: 1)
            .frame(width: max(2, editor.cut.duration * pps), height: h)
            .offset(x: mid - time * pps)
          Rectangle().fill(.white).frame(width: 2, height: h + 14).offset(x: mid - 1, y: -7)
        }
        .frame(width: g.size.width, height: h, alignment: .topLeading)
        .contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 0)
            .onChanged { v in
              let start = from ?? time
              if from == nil { from = start }
              scrub(start - v.translation.width / pps)
            }
            .onEnded { _ in from = nil; letGo() }
        )
        .accessibilityElement()
        .accessibilityLabel("Cover frame")
        .accessibilityValue(TimelineEditor.clock(time))
        .accessibilityAdjustableAction { d in scrub(time + (d == .increment ? 0.5 : -0.5)); letGo() }
        .accessibilityIdentifier("cover.strip")
        upload().offset(x: mid - time * pps - 12 - 64)
      }
      .frame(width: g.size.width, height: h, alignment: .topLeading)
    }
  }

  /// A piece's filmstrip, only the tiles on screen.
  private func piece(_ p: TimelineCut.Piece, x: CGFloat, height: CGFloat, screen: CGFloat) -> some View {
    let w = max(2, p.length * pps)
    let lo = max(0, -x), hi = min(w, screen - x)
    let tiles = hi <= lo ? [] : Array(Int(lo / tile)...Int(max(lo, hi - 1) / tile))
    return ZStack(alignment: .topLeading) {
      Rectangle().fill(VA.card)
      ForEach(tiles, id: \.self) { k in
        let t = p.source(at: (Double(k) * tile + tile / 2) / pps)
        Group {
          if let f = editor.filmstrip.frame(p.clip, at: min(t, p.b)) { Image(uiImage: f).resizable().scaledToFill() }
          else { Rectangle().fill(VA.text.opacity(0.08)) }
        }
        .frame(width: tile, height: height).clipped()
        .offset(x: CGFloat(k) * tile)
      }
    }
    .frame(width: w, height: height, alignment: .topLeading)
    .clipped()
    .offset(x: x)
  }
}

/// What's on the cover over its frame, each drawn as the saved cover draws it (CoverPainter) at the edit's size and
/// shown scaled to the canvas. A click selects one. The selected one has a box: a thin white outline with ✕ (delete),
/// the pencil (its tools), duplicate, and a handle to turn and size it with a drag; a drag moves it anywhere, a pinch
/// sizes it, a twist turns it, and the buttons hide while a gesture is under way (one undo step when it ends). A
/// new text shows "Enter text" until something's typed.
struct CoverLayersView: View {
  let model: CoverEditorModel
  /// The edit's frame, in pixels.
  let frame: CGSize
  /// The selected layer's box alone (drawn over the canvas's edges), or the layers.
  var box = false
  /// Each text's picture, and what it was drawn for: one per layer, so a pinch through many sizes keeps only the last.
  @State private var rasters: [String: (key: String, image: CGImage, margin: Double)] = [:]
  /// A layer's picture, the room round it (a text's outlines and shadow), and its size on the edit's frame in pixels.
  typealias Drawn = (image: CGImage, margin: Double, size: CGSize)

  var body: some View {
    GeometryReader { g in
      let k = g.size.width / max(1, frame.width)
      ZStack(alignment: .topLeading) {
        ForEach(box ? [] : model.cover.layers) { l in
          if let r = picture(l) {
            let selected = model.selected == l.id
            Image(decorative: r.image, scale: 1).resizable()
              .frame(width: r.size.width * k, height: r.size.height * k)
              .opacity((l.text ?? "").isEmpty && l.kind == .text ? 0.55 : 1)
              .scaleEffect(x: l.flipX == true ? -1 : 1, y: l.flipY == true ? -1 : 1)
              .contentShape(Middle(size: Self.grab(r, k: k)))
              .rotationEffect(.degrees(l.rotate ?? 0))
              .opacity(l.opacity ?? 1)
              .position(x: l.x * g.size.width, y: l.y * g.size.height)
              .onTapGesture { model.select(l.id) }
              .modifier(LayerFingers(editor: model, id: l.id, canvas: g.size, on: selected, touching: { model.touching = $0 }))
              .accessibilityElement()
              .accessibilityLabel(l.kind == .text ? "Text: " + l.lines.joined(separator: " ") : l.kind == .sticker ? "Sticker"
                                  : l.kind == .shape ? "Shape: " + ShapeSticker.name(l.shape ?? "square") : "Photo")
              .accessibilityValue(describe(l))
              .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
              .accessibilityAction { model.select(l.id) }
              .accessibilityIdentifier("cover.layer.\(l.id)")
              .contextMenu {
                Button { model.duplicateLayer(l.id) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                if let idx = model.cover.layers.firstIndex(where: { $0.id == l.id }) {
                  let frontPlace = model.cover.layers.count - 1 - idx
                  if frontPlace > 0 {
                    Button { model.moveLayer(l.id, toPlace: frontPlace - 1) } label: { Label("Bring Forward", systemImage: "arrow.up") }
                    Button { model.moveLayer(l.id, toPlace: 0) } label: { Label("Bring to Front", systemImage: "square.3.layers.3d.top.filled") }
                  }
                  if frontPlace < model.cover.layers.count - 1 {
                    Button { model.moveLayer(l.id, toPlace: frontPlace + 1) } label: { Label("Send Backward", systemImage: "arrow.down") }
                    Button { model.moveLayer(l.id, toPlace: model.cover.layers.count - 1) } label: { Label("Send to Back", systemImage: "square.3.layers.3d.bottom.filled") }
                  }
                }
                Divider()
                Button(role: .destructive) { model.deleteLayer(l.id) } label: { Label("Delete", systemImage: "trash") }
              }
          }
        }
        if box, let l = model.selectedLayer, let r = picture(l) { outline(l, r, k: k, in: g.size) }
      }
    }
    .coordinateSpace(.named(LayerCanvas.space))
  }

  /// Where a layer is grabbed and its box: round its words (or picture), at least big enough that the box's corner
  /// buttons sit clear of a small text, so a click meant for it doesn't land on ✕.
  static func grab(_ r: Drawn, k: CGFloat) -> CGSize {
    CGSize(width: max(64, (r.size.width - 2 * r.margin) * k), height: max(44, (r.size.height - 2 * r.margin) * k))
  }

  /// What VoiceOver (and the UI tests) hear about a layer: a text's font first, its look last.
  private func describe(_ l: Cover.Layer) -> String {
    var parts = l.kind == .text ? [l.font ?? Graphics.textFonts[0].name] : []
    parts.append("at \(Int((l.x * 100).rounded()))% \(Int((l.y * 100).rounded()))%")
    parts.append("size \(Int((l.size * 1000).rounded()))")
    parts.append("turned \(Int((l.rotate ?? 0).rounded()))°")
    if let o = l.opacity, o < 1 { parts.append("opacity \(Int((o * 100).rounded()))%") }
    if l.flipX == true { parts.append("mirrored") }
    if l.flipY == true { parts.append("upside down") }
    if l.cutout == true { parts.append("background removed") }
    if let t = CoverTemplate.named(l.template), t.id != "default" { parts.append("\(t.name) look") }
    if l.kind == .shape {
      parts.append(l.filled == false ? "no fill" : "fill \(l.color ?? "#ffffff")")
      if let w = l.strokeWidth, w > 0 { parts.append("outline \(l.stroke ?? "#000000") \(Int((w * 1000).rounded()))") }
    }
    return parts.joined(separator: ", ")
  }

  /// A rectangle of `size` in the middle of the view (a layer's grab area, which can be bigger than a small text).
  private struct Middle: Shape {
    let size: CGSize
    func path(in r: CGRect) -> Path { Path(CGRect(x: r.midX - size.width / 2, y: r.midY - size.height / 2, width: size.width, height: size.height)) }
  }

  /// The selected layer's box: ✕, the pencil (a text's or a sticker's tools), duplicate on a text and mirror on the others.
  private func outline(_ l: Cover.Layer, _ r: Drawn, k: CGFloat, in size: CGSize) -> some View {
    let duplicate = LayerBox.Corner(icon: "plus.square.on.square", label: "Duplicate", id: "duplicate") { model.duplicateLayer(l.id) }
    let mirror = LayerBox.Corner(icon: "arrow.left.and.right.righttriangle.left.righttriangle.right", label: "Mirror", id: "mirror") { model.flip(l.id) }
    return LayerBox(editor: model, id: l.id, center: CGPoint(x: l.x * size.width, y: l.y * size.height), turn: l.rotate ?? 0, size: Self.grab(r, k: k),
                    canvas: size, idPrefix: "cover.box.",
                    topLeft: LayerBox.Corner(icon: "xmark", label: "Delete", id: "delete") { model.deleteLayer(l.id) },
                    topRight: l.kind == .photo ? nil : LayerBox.Corner(icon: "pencil", label: "Edit", id: "edit") {
                      if l.kind == .text { model.textTools = true } else { model.stickerTools = true }
                    },
                    bottomLeft: l.kind == .text ? duplicate : mirror,
                    buttons: !model.touching)
  }

  /// A layer's picture: a text's (kept while its words and look stay the same; a new, empty text shows "Enter text"), or
  /// a photo's at its size.
  private func picture(_ l: Cover.Layer) -> Drawn? {
    if l.kind == .shape {                                        // (drawn as the saved cover draws it, kept while it's the same)
      let key = [l.shape ?? "", "\(l.size)", "\(l.shapeAspect)", l.color ?? "", "\(l.filled != false)", l.stroke ?? "", "\(l.strokeWidth ?? 0)"].joined(separator: "|")
      let size = CoverPainter.shapeSize(l, frameWidth: frame.width)
      if let r = rasters[l.id], r.key == key { return (r.image, 0, size) }
      guard let made = CoverPainter.shape(l, frameWidth: frame.width) else { return nil }
      let ids = Set(model.cover.layers.map(\.id))
      DispatchQueue.main.async {
        rasters = rasters.filter { ids.contains($0.key) }
        rasters[l.id] = (key, made, 0)
      }
      return (made, 0, size)
    }
    guard l.kind == .text else {
      guard let img = model.picture(of: l), img.width > 0 else { return nil }
      let w = l.size * frame.width
      return (img, 0, CGSize(width: w, height: w * Double(img.height) / Double(img.width)))
    }
    var shown = l
    if (l.text ?? "").isEmpty { shown.text = "Enter text" }
    let key = [shown.text ?? "", "\(l.size)", l.font ?? "", l.color ?? "", l.style ?? "", l.align ?? "", l.edge ?? "",
               l.look.map { String(describing: $0) } ?? ""].joined(separator: "|")
    func drawn(_ t: (image: CGImage, margin: Double)) -> Drawn { (t.image, t.margin, CGSize(width: t.image.width, height: t.image.height)) }
    if let r = rasters[l.id], r.key == key { return drawn((r.image, r.margin)) }
    guard let made = CoverPainter.text(shown, frameWidth: frame.width) else { return nil }
    let ids = Set(model.cover.layers.map(\.id))
    DispatchQueue.main.async {
      rasters = rasters.filter { ids.contains($0.key) }            // layers gone: their pictures too
      rasters[l.id] = (key, made.image, made.margin)
    }
    return drawn(made)
  }
}

@MainActor @Observable
final class CoverEditorModel {
  enum Tab: String, CaseIterable {
    case select, text, stickers
    var title: String { switch self { case .select: "Select"; case .text: "Text"; case .stickers: "Stickers" } }
    var icon: String { switch self { case .select: "photo.on.rectangle.angled"; case .text: "textformat"; case .stickers: "face.smiling" } }
  }

  let editor: TimelineEditorModel
  /// The canvas's frame: a copy of the editor's preview, so the editor's playhead stays where it was.
  let player = AVPlayer()
  var cover: Cover {
    didSet { if cover.picture != oldValue.picture { loadPicture() } }
  }
  /// What it opened with (its draft, its saved cover, or VidAgent's): ✕ asks first only when it's changed.
  let opened: Cover
  /// The video's saved cover when it opened: what Leave's changes are made on (one saved meanwhile, by the AI for
  /// one, then wins over them next time).
  private let savedAtOpen: Cover?
  /// The strip's playhead (the frame on the canvas); the cover's once it's let go.
  private(set) var time: Double
  var tab = Tab.select
  private(set) var saving = false
  /// The cover's own steps, as the editor's (its Step stack): what to go back to, and what changed it ("Frame").
  struct Step { let cover: Cover; let name: String }
  private(set) var undo: [Step] = []
  private(set) var redo: [Step] = []
  /// A short note over the canvas ("Undo: Frame"), gone after a moment.
  private(set) var notice: String?
  @ObservationIgnored private var noticeTask: Task<Void, Never>?
  /// Compare held: the frame alone.
  var comparing = false
  /// The uploaded photo, while it's the cover's picture (and the strip isn't being slid).
  private(set) var picture: UIImage?
  @ObservationIgnored private var scrubbing = false
  /// Why Save didn't keep the cover (the editor stays open to try again).
  var problem: String?

  init(editor: TimelineEditorModel) {
    self.editor = editor
    let start = VideoCover.draft(over: editor.cover, dir: editor.store.dir) ?? editor.cover ?? editor.autoCover ?? Cover(time: 0, auto: true)
    cover = start
    opened = start
    savedAtOpen = editor.cover
    time = start.frame(in: editor.cut)
    player.isMuted = true
    Task { [weak self] in
      guard let self, let item = await editor.coverItem() else { return }
      self.player.replaceCurrentItem(with: item)
      self.seek()
    }
    seek()
    loadPicture()
  }

  /// Whether the cover's changed since it opened (✕ asks first).
  var changed: Bool { cover != opened }
  var stepped: Bool { !undo.isEmpty || !redo.isEmpty }
  /// Layers & Compare stay reachable whenever the cover already has layers or a custom backdrop.
  var hasCanvasControls: Bool { stepped || !cover.layers.isEmpty || cover.picture != nil }
  /// True while the Text tab's field is being typed in, so the tab bar hides.
  var typingText = false

  func setTextColor(_ hex: String) {
    guard let id = selectedText?.id, let i = cover.layers.firstIndex(where: { $0.id == id }) else { return }
    change("Text color") { c in
      var look = c.layers[i].look ?? CoverTemplate.all[0].look
      look.fill = hex
      look.gradient = nil
      c.layers[i].look = look
      c.layers[i].color = hex
    }
  }

  func setTextAlign(_ align: String) {
    guard let id = selectedText?.id, let i = cover.layers.firstIndex(where: { $0.id == id }) else { return }
    change("Align") { c in
      c.layers[i].align = align == "center" ? nil : align
    }
  }

  func toggleTextBox() {
    guard let id = selectedText?.id, let i = cover.layers.firstIndex(where: { $0.id == id }) else { return }
    change("Text box") { c in
      var look = c.layers[i].look ?? CoverTemplate.all[0].look
      if look.box != nil {
        look.box = nil
        look.boxRadius = nil
        look.boxPad = nil
      } else {
        look.box = "#000000"
        look.boxRadius = 0.25
        look.boxPad = [0.24, 0.1]
      }
      c.layers[i].look = look
    }
  }

  /// One step of the cover's own undo.
  func change(_ name: String, _ f: (inout Cover) -> Void) {
    var next = cover
    f(&next)
    guard next != cover else { return }
    undo.append(Step(cover: cover, name: name))
    redo = []
    cover = next
  }

  func undoLast() {
    endTyping()
    guard let last = undo.popLast() else { return }
    redo.append(Step(cover: cover, name: last.name))
    cover = last.cover
    follow()
    show("Undo: \(last.name)")
  }

  func redoLast() {
    endTyping()
    guard let next = redo.popLast() else { return }
    undo.append(Step(cover: cover, name: next.name))
    cover = next.cover
    follow()
    show("Redo: \(next.name)")
  }

  /// The strip goes to the cover's frame (after an undo or redo); a layer that's gone isn't selected.
  private func follow() {
    if layer(selected) == nil { selected = nil }
    guard cover.picture == nil else { return }
    time = cover.frame(in: editor.cut)
    seek()
  }

  func show(_ text: String, for seconds: Double = 1.2) {
    notice = text
    noticeTask?.cancel()
    noticeTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(seconds))
      guard !Task.isCancelled else { return }
      self?.notice = nil
    }
  }

  func scrub(to t: Double) {
    if !scrubbing { scrubbing = true; picture = nil }
    time = min(max(0, t), max(0, editor.cut.duration - 0.01))
    seek()
  }

  /// Let go: the frame under the line is the cover's, kept on its footage too (Cover.pick); one step.
  func letGo() {
    scrubbing = false
    change("Frame") { $0.pick(time, in: editor.cut) }
  }

  private func seek() { player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }

  /// Upload: a photo from the library in the frame's place, filling the video's shape (one step). It joins the video's
  /// media, so the cover's picture is kept with the video and the AI can see it.
  func upload(_ data: Data, ext: String) async {
    guard let clip = editor.store.adoptData(data, prefix: "cover", ext: ext) else { show("Couldn't add that photo"); return }
    change("Photo") { $0.picture = clip.id }
  }

  /// Replaces the cover backdrop with a crisp gradient color scheme PNG (one undoable step).
  func applyBackgroundPreset(_ preset: CoverBackgroundPreset) {
    // A scheme picked before is already a photo in the project: use it, don't add another on every tap.
    let prefix = preset.clipPrefix(size: editor.frameSize)
    let made = editor.store.clips.first { clip in
      clip.id.hasPrefix(prefix + "-") && FileManager.default.fileExists(atPath: clip.file.path)
    }
    if let made {
      change("Background") { $0.picture = made.id }
      show("\(preset.name) background")
      return
    }
    guard let data = preset.renderPNG(size: editor.frameSize),
          let clip = editor.store.adoptData(data, prefix: prefix, ext: "png") else {
      show("Couldn't apply background")
      return
    }
    change("Background") { $0.picture = clip.id }
    show("\(preset.name) background")
  }

  /// Restores the cover backdrop back to the current timeline video frame (one undoable step).
  func useVideoFrame() {
    guard cover.picture != nil else { return }
    change("Video frame") {
      $0.picture = nil
      $0.pick(time, in: editor.cut)
    }
    show("Using video frame")
  }

  /// Renders the current cover draft (without closing the editor) to PNG data for direct export.
  func exportPNGData() async -> Data? {
    guard !saving, !cutting else { return nil }
    endTyping()
    var shot = cover
    if shot.picture == nil { shot.pick(time, in: editor.cut) }
    guard let drawn = await editor.drawCover(shot) else { return nil }
    return UIImage(cgImage: drawn).pngData()
  }

  private func loadPicture() {
    picture = cover.picture.flatMap { editor.store.media[$0] }.flatMap { TimelinePreview.photo($0, side: 1600) }
  }

  /// Leave: what changed is kept for next time (not the video's cover until it's saved), without its undo steps.
  func leave() { endTyping(); VideoCover.keepDraft(cover, on: savedAtOpen, dir: editor.store.dir) }

  // MARK: what's on the cover: texts (stickers and photos to come)

  /// The selected layer (its id): its box on the canvas and its tools.
  var selected: String? { didSet { if selected != oldValue { textTools = false; stickerTools = false; opacityOpen = false } } }
  /// The pencil's tools for the selected sticker, in place of the Stickers panel.
  var stickerTools = false
  /// The pencil's tools for the selected text, in place of the Text panel.
  var textTools = false
  /// Layers' list, open across the tabs until Layers is tapped again.
  var layersOpen = false
  /// Photos' pictures on the canvas, by picture and Remove BG (picture(of:)), and the ones already asked for.
  var pictures: [String: CGImage] = [:]
  @ObservationIgnored var askedPictures: Set<String> = []
  /// Photos Remove BG found nothing in front of: shown as they are, and the switch says so (never "removed").
  @ObservationIgnored var noSubject: Set<String> = []
  /// How many times a picture couldn't be had (a sticker offline): it's asked again a few seconds later, ten times.
  @ObservationIgnored var pictureTries: [String: Int] = [:]
  /// The photo tools' Opacity ruler, open under them.
  var opacityOpen = false
  /// Remove BG at work on the selected photo.
  var cutting = false
  enum TextTab: String, CaseIterable { case templates = "Text template", fonts = "Trending fonts" }
  var textTab = TextTab.templates
  var touching = false
  /// Asks the Text panel to focus its field (a text just added, the tools' Edit).
  var wantsTyping = false
  /// The cover as it was when typing began (the whole session is one step), and whether its text is a new one.
  @ObservationIgnored private var typingBase: Cover?
  @ObservationIgnored private var typingAdded = false
  /// The cover as it was when a gesture began on a layer (a move, a pinch, a turn: one step when it ends).
  @ObservationIgnored private var gestureBase: Cover?

  func layer(_ id: String?) -> Cover.Layer? { cover.layers.first { $0.id == id } }
  var selectedLayer: Cover.Layer? { layer(selected) }
  var selectedText: Cover.Layer? { selectedLayer.flatMap { $0.kind == .text ? $0 : nil } }

  /// A layer tapped (nil: a tap off them): a text opens the Text tab on it, a sticker or shape the Stickers tab.
  func select(_ id: String?) {
    if id != selected { endTyping() }
    selected = id
    if layer(id)?.kind == .text { tab = .text } else if layer(id)?.kind == .sticker || layer(id)?.kind == .shape { tab = .stickers }
  }

  /// A new text: in the middle of the cover in the Default template's look, in `font`, or in `template`'s look
  /// with its words.
  private func newText(font: String?, template: CoverTemplate? = nil) -> Cover.Layer {
    let t = template ?? CoverTemplate.all[0]
    var l = Cover.Layer(kind: .text, x: 0.5, y: 0.5, size: t.size, text: template?.words ?? "")
    l.font = font ?? t.font
    l.look = t.look
    l.template = t.id
    if t.rotate != 0 { l.rotate = t.rotate }
    return l
  }

  /// Add text: a new one, selected, ready for typing; it's one step with what's typed into it.
  func addText(font: String? = nil, template: CoverTemplate? = nil) {
    endTyping()
    typingBase = cover
    typingAdded = true
    let l = newText(font: font, template: template)
    cover.layers.append(l)
    selected = l.id
    tab = .text
    wantsTyping = true
  }

  /// What's typed: the selected text's words, redrawn on the cover with each key; with nothing selected, a new text.
  func type(_ words: String) {
    guard let id = selectedText?.id, let i = cover.layers.firstIndex(where: { $0.id == id }) else {
      guard !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
      if typingBase == nil { typingBase = cover }
      typingAdded = true
      var l = newText(font: nil)
      l.text = words
      cover.layers.append(l)
      selected = l.id
      return
    }
    if typingBase == nil { typingBase = cover }
    cover.layers[i].text = words
  }

  func beginTyping() { if typingBase == nil { typingBase = cover } }

  /// Typing ended: the typing is one step ("Add text", "Edit text"); a text left empty is dropped.
  func endTyping() {
    guard let base = typingBase else { return }
    typingBase = nil
    defer { typingAdded = false }
    if let l = selectedText, (l.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      cover.layers.removeAll { $0.id == l.id }
      selected = nil
    }
    guard cover != base else { return }
    undo.append(Step(cover: base, name: typingAdded ? "Add text" : "Edit text"))
    redo = []
  }

  /// A template tapped: the selected text restyled in its look (its words kept; one step, or part of its typing), else a
  /// new text in its look with its words.
  func pickTemplate(_ t: CoverTemplate) {
    guard let id = selectedText?.id, let i = cover.layers.firstIndex(where: { $0.id == id }) else { addText(template: t); return }
    let restyle = { (c: inout Cover) in
      c.layers[i].look = t.look; c.layers[i].template = t.id; c.layers[i].font = t.font
      c.layers[i].style = nil; c.layers[i].color = nil; c.layers[i].edge = nil
    }
    if typingBase != nil { restyle(&cover) } else { change("Template", restyle) }
  }

  /// A Trending font tapped: the selected text's font (one step, or part of its typing), else a new text in it.
  func pickFont(_ name: String) {
    guard let id = selectedText?.id, let i = cover.layers.firstIndex(where: { $0.id == id }) else { addText(font: name); return }
    if typingBase != nil { cover.layers[i].font = name } else { change("Font") { $0.layers[i].font = name } }
  }

  /// A layer dragged in Layers to `place` in its list (0: in front of the rest): one step.
  func moveLayer(_ id: String, toPlace place: Int) {
    endTyping()
    guard let from = cover.layers.firstIndex(where: { $0.id == id }) else { return }
    let to = min(max(0, cover.layers.count - 1 - place), cover.layers.count - 1)
    guard to != from else { return }
    change("Layer order") { c in c.layers.insert(c.layers.remove(at: from), at: to) }
  }

  func deleteLayer(_ id: String) {
    endTyping()
    change("Delete") { $0.layers.removeAll { $0.id == id } }
    if selected == id { selected = nil }
  }

  func duplicateLayer(_ id: String) {
    endTyping()
    guard var copy = layer(id) else { return }
    copy.id = Cover.newID()
    copy.x += 0.04
    copy.y += 0.03
    change("Duplicate") { $0.layers.append(copy) }
    selected = copy.id
  }

  /// A gesture begun on a layer: what it was, for the one step when it ends.
  func beginGesture() {
    guard gestureBase == nil else { return }
    endTyping()
    gestureBase = cover
  }
  /// The layer as the gesture moves it, live.
  func place(_ id: String, _ f: (inout Cover.Layer) -> Void) {
    guard let i = cover.layers.firstIndex(where: { $0.id == id }) else { return }
    f(&cover.layers[i])
  }
  func endGesture(_ name: String) {
    guard let base = gestureBase else { return }
    gestureBase = nil
    guard cover != base else { return }
    undo.append(Step(cover: base, name: name))
    redo = []
  }

  /// Save: the cover drawn at the video's size and kept as the video's; false when it couldn't be drawn.
  func save() async -> Bool {
    guard !saving, !cutting else { return false }          // a cut-out on its way would be left out
    saving = true
    defer { saving = false }
    endTyping()                                            // a new text left empty isn't kept
    if cover.picture == nil { cover.pick(time, in: editor.cut) }
    let shot = cover                                       // what's drawn is what's kept, whatever changes meanwhile
    guard let drawn = await editor.drawCover(shot) else { problem = "The cover couldn't be drawn. Try again."; return false }
    do { try editor.saveCover(shot, picture: drawn) } catch { problem = error.localizedDescription; return false }
    VideoCover.keepDraft(nil, dir: editor.store.dir)
    return true
  }
}

// The shared gesture and box (TimelineLayerBox).
extension CoverEditorModel: LayerEditor {
  func layerPlace(_ id: String) -> LayerPlace? {
    layer(id).map { LayerPlace(x: $0.x, y: $0.y, size: $0.size, rotate: $0.rotate ?? 0) }
  }
  func setLayerPlace(_ id: String, _ p: LayerPlace, part: LayerPart) {
    place(id) {
      $0.x = p.x; $0.y = p.y; $0.size = min(3, max(0.01, p.size))
      if p.rotate != ($0.rotate ?? 0) { $0.rotate = p.rotate }     // a layer never turned stays without a turn
    }
  }
  func beginLayerGesture() { beginGesture() }
  func endLayerGesture(_ name: String) { endGesture(name) }
}
