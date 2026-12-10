// Photos on the cover: the tab opens Apple's photo picker (no Photos permission) and the photo lands in the middle of
// the cover, selected, over what's there. Its box has ✕, mirror and the corner that turns and sizes it; a drag moves
// it, a pinch sizes it. While it's selected its tools take the panel's place, in a row that scrolls sideways: Add photo,
// Replace (the picture swapped, everything else kept), Remove BG (a switch: Apple's cut-out of what stands out in front,
// "Background removed" / "Background restored"), Opacity (a ruler under the tools, 100% at first, kept when another tool
// is tapped), Horizontal and Vertical (flips), Duplicate and Delete. Each is one step.
import SwiftUI
import PhotosUI
import VideoAgentCore

struct CoverPhotoTools: View {
  let model: CoverEditorModel
  /// A sticker's tools (its pencil's): the same less Add photo, Replace and Remove BG.
  var sticker = false
  /// The Mac's Replace from a file in Finder, for the photo with this id (the cover editor owns the file panel).
  var replaceFromFinder: ((String) -> Void)? = nil
  @State private var add: PhotosPickerItem?
  @State private var replace: PhotosPickerItem?

  var body: some View {
    let l = model.selectedLayer
    VStack(spacing: 10) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 0) {
          if !sticker {
            PhotosPicker(selection: $add, matching: .images) { label("Add photo", "photo.badge.plus") }
              .simultaneousGesture(TapGesture().onEnded { model.opacityOpen = false })
              .accessibilityLabel("Add photo")
              .accessibilityIdentifier("cover.photoTool.AddPhoto")
            PhotosPicker(selection: $replace, matching: .images) { label("Replace", "arrow.triangle.2.circlepath") }
              .simultaneousGesture(TapGesture().onEnded { model.opacityOpen = false })
              .accessibilityLabel("Replace")
              .accessibilityIdentifier("cover.photoTool.Replace")
            tool("From video", "film") { let id = l?.id; Task { await model.addFramePhoto(replacing: id) } }
            if let replaceFromFinder {
              tool("From Files", "folder") { if let id = l?.id { replaceFromFinder(id) } }
            }
            tool("Remove BG", "person.and.background.dotted", on: l?.cutout == true) { Task { await model.toggleCutout() } }
          }
          tool("Opacity", "drop", on: model.opacityOpen, closes: false) { model.opacityOpen.toggle() }
          tool("Horizontal", "arrow.left.and.right.righttriangle.left.righttriangle.right") { if let id = l?.id { model.flip(id) } }
          tool("Vertical", "arrow.up.and.down.righttriangle.up.righttriangle.down") { if let id = l?.id { model.flip(id, vertical: true) } }
          tool("Duplicate", "plus.square.on.square") { if let id = l?.id { model.duplicateLayer(id) } }
          tool("Delete", "trash") { if let id = l?.id { model.deleteLayer(id) } }
        }
        .padding(.horizontal, 8)
      }
      if model.opacityOpen, let l {
        CoverOpacityRuler(model: model, id: l.id, opacity: l.opacity ?? 1).padding(.horizontal, 16)
      }
    }
    .padding(.top, 14).padding(.bottom, 10)
    .onChange(of: add) { _, item in load(item) { model.addPhoto($0, ext: $1) }; add = nil }
    .onChange(of: replace) { _, item in
      let target = model.selectedLayer?.id                  // the photo it's for, whatever's selected when it's loaded
      load(item) { model.replacePhoto($0, ext: $1, in: target) }
      replace = nil
    }
  }

  private func load(_ item: PhotosPickerItem?, _ use: @escaping (Data, String) -> Void) {
    guard let item else { return }
    Task {
      guard let data = try? await item.loadTransferable(type: Data.self) else { return }
      use(data, item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg")
    }
  }

  private func label(_ name: String, _ icon: String, on: Bool = false) -> some View {
    VStack(spacing: 6) {
      Image(systemName: icon).font(.system(size: 17)).frame(width: 44, height: 44)
        .background(Color(white: 0.15), in: Circle())
      Text(name).font(.caption2).lineLimit(1)
    }
    .foregroundStyle(on ? VA.gold : VA.text)
    .frame(width: 74)
    .contentShape(Rectangle())
    .accessibilityHidden(true)
  }

  private func tool(_ name: String, _ icon: String, on: Bool = false, closes: Bool = true, action: @escaping () -> Void) -> some View {
    Button { if closes { model.opacityOpen = false }; action() } label: { label(name, icon, on: on) }
      .buttonStyle(.plain)
      .accessibilityLabel(name)
      .accessibilityAddTraits(on ? .isSelected : [])
      .accessibilityIdentifier("cover.photoTool." + name.replacingOccurrences(of: " ", with: ""))
  }
}

/// Opacity: a ruler of ticks sliding under a fixed mark, the percent under it; live as it slides, one step when it's
/// let go.
struct CoverOpacityRuler: View {
  let model: CoverEditorModel
  let id: String
  let opacity: Double
  @State private var from: Double?
  private let perPercent: CGFloat = 4

  var body: some View {
    VStack(spacing: 2) {
      GeometryReader { geo in
        let mid = geo.size.width / 2, value = opacity * 100
        ZStack(alignment: .topLeading) {
          ForEach(0...50, id: \.self) { k in
            let x = mid + (CGFloat(k * 2) - value) * perPercent
            if x > -10 && x < geo.size.width + 10 {
              Rectangle().fill(k % 5 == 0 ? VA.text : VA.dim).frame(width: k % 5 == 0 ? 1.5 : 1, height: k % 5 == 0 ? 14 : 9)
                .position(x: x, y: 10)
            }
          }
          Capsule().fill(VA.gold).frame(width: 2.5, height: 20).position(x: mid, y: 10)
        }
        .frame(width: geo.size.width, height: geo.size.height)
        .contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 1)
            .onChanged { g in
              let start = from ?? value
              if from == nil { from = start; model.beginGesture() }
              let v = min(100, max(0, start - Double(g.translation.width / perPercent)))
              model.place(id) { $0.opacity = v >= 99.5 ? nil : v / 100 }
            }
            .onEnded { _ in from = nil; model.endGesture("Opacity") }
        )
      }
      .frame(height: 22)
      .clipped()
      Text("\(Int((opacity * 100).rounded()))%").font(.caption.monospacedDigit()).foregroundStyle(VA.text)
    }
    .accessibilityElement()
    .accessibilityLabel("Opacity")
    .accessibilityValue("\(Int((opacity * 100).rounded()))%")
    .accessibilityAdjustableAction { d in
      model.beginGesture()
      model.place(id) { let v = min(1, max(0, ($0.opacity ?? 1) + (d == .increment ? 0.1 : -0.1))); $0.opacity = v >= 0.995 ? nil : v }
      model.endGesture("Opacity")
    }
    .accessibilityIdentifier("cover.opacity")
  }
}

extension CoverEditorModel {
  /// A photo's or sticker's picture as the canvas shows it (a photo's background off with Remove BG), made off the main
  /// thread the first time it's asked for (VideoCover.layerPicture); nil until then.
  func picture(of l: Cover.Layer) -> CGImage? {
    guard let image = l.image, l.kind != .text else { return nil }
    let cut = l.cutout == true && !noSubject.contains(image)
    let key = image + (cut ? "|cut" : "")
    if let p = pictures[key] { return p }
    guard !askedPictures.contains(key) else { return nil }
    askedPictures.insert(key)
    let media = editor.store.media
    var plain = l
    plain.cutout = nil
    Task { [weak self] in
      guard let full = await VideoCover.layerPicture(plain, media: media, side: 1600) else {
        // couldn't be had (a sticker while offline): asked again in a few seconds, so it shows once it can
        guard let self else { return }
        let tries = (self.pictureTries[key] ?? 0) + 1
        self.pictureTries[key] = tries
        guard tries <= 10 else { return }
        try? await Task.sleep(for: .seconds(3))
        self.askedPictures.remove(key)
        self.pictures[key] = nil                               // a change: the canvas asks for it again
        return
      }
      let made = cut ? await Task.detached(priority: .userInitiated) { CoverPhoto.cutout(full) }.value : nil
      guard let self else { return }
      if !cut { self.pictures[key] = full }
      else if let made { self.pictures[key] = made }
      else {                                                 // nothing in front: the photo as it is, kept apart from cut-outs
        self.noSubject.insert(image)
        self.pictures[image] = full
      }
    }
    return nil
  }

  func addPhoto(_ data: Data, ext: String, prefix: String = "cover") {
    endTyping()
    guard let clip = editor.store.adoptData(data, prefix: prefix, ext: ext) else { show("Couldn't add that photo"); return }
    var l = Cover.Layer(kind: .photo, x: 0.5, y: 0.5, size: 0.45)
    l.image = clip.id
    change("Add photo") { $0.layers.append(l) }
    selected = l.id
  }

  /// Replace: photo `id`'s picture swapped (the one selected when the picker gave it); its place, size, turn, flips,
  /// opacity and Remove BG kept.
  func replacePhoto(_ data: Data, ext: String, in id: String?, prefix: String = "cover") {
    guard let id, cover.layers.contains(where: { $0.id == id && $0.kind == .photo }) else { return }
    guard let clip = editor.store.adoptData(data, prefix: prefix, ext: ext) else { show("Couldn't add that photo"); return }
    change("Replace") { c in
      if let i = c.layers.firstIndex(where: { $0.id == id }) { c.layers[i].image = clip.id }
    }
  }

  /// The Mac's From video: the frame under the Select strip's line as a photo layer (or in photo `id`'s place), so
  /// Remove BG can cut it out and a colour background can go behind it; a colour background takes the frame's own
  /// place, so the frame couldn't be both. The frame alone, drawn as the cover's is (no picture, no layers). Its file
  /// is named cover-frame-N, so a list of the project's media can tell it from footage.
  func addFramePhoto(replacing id: String? = nil) async {
    endTyping()
    var shot = Cover(time: time)
    shot.pick(time, in: editor.cut)
    guard let cg = await editor.drawCover(shot), let data = UIImage(cgImage: cg).pngData() else {
      show("Couldn't grab that frame")
      return
    }
    if let id {
      replacePhoto(data, ext: "png", in: id, prefix: "cover-frame")
    } else {
      addPhoto(data, ext: "png", prefix: "cover-frame")
    }
  }

  /// Remove BG on the selected photo, a switch. The cut-out is made before it's a step, so a photo where nothing
  /// stands out says so and stays as it was.
  func toggleCutout() async {
    guard let l = selectedLayer, l.kind == .photo, let image = l.image, !cutting else { return }
    if l.cutout == true {
      change("Remove BG") { c in if let i = c.layers.firstIndex(where: { $0.id == l.id }) { c.layers[i].cutout = nil } }
      show("Background restored", for: 2.5)
      return
    }
    let key = image + "|cut"
    if pictures[key] == nil {
      if noSubject.contains(image) { show("Nothing stands out in front to keep", for: 2.5); return }
      guard let url = editor.store.media[image] else { return }
      cutting = true
      let made = await Task.detached(priority: .userInitiated) { CoverPhoto.picture(url, side: 1600).flatMap(CoverPhoto.cutout) }.value
      cutting = false
      if let made { pictures[key] = made; askedPictures.insert(key) } else { noSubject.insert(image) }
      // the photo replaced (or a Replace undone) meanwhile: this cut-out was of the other picture
      guard cover.layers.contains(where: { $0.id == l.id && $0.image == image }) else { return }
      guard made != nil else { show("Nothing stands out in front to keep", for: 2.5); return }
    }
    change("Remove BG") { c in
      if let i = c.layers.firstIndex(where: { $0.id == l.id && $0.image == image }) { c.layers[i].cutout = true }
    }
    show("Background removed", for: 2.5)
  }

  /// A photo mirrored left to right (Horizontal, the box's mirror) or turned upside down (Vertical): one step.
  func flip(_ id: String, vertical: Bool = false) {
    endTyping()
    change(vertical ? "Vertical" : "Horizontal") { c in
      guard let i = c.layers.firstIndex(where: { $0.id == id }) else { return }
      if vertical { c.layers[i].flipY = c.layers[i].flipY == true ? nil : true }
      else { c.layers[i].flipX = c.layers[i].flipX == true ? nil : true }
    }
  }
}
