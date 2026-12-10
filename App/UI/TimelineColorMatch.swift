// Color match's picker: the reference big, then Select from video (slide through the video for a frame) or
// Upload (an image from Photos), and Apply. ✕ leaves without changing anything.
import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct ColorMatchPicker: View {
  /// The video's length, and its frame at a time on the timeline.
  let duration: Double
  let frame: (Double) async -> UIImage?
  let apply: (UIImage) -> Void
  let cancel: () -> Void
  @State private var upload = false
  @State private var t = 0.0
  @State private var shown: UIImage?
  @State private var uploaded: UIImage?
  @State private var item: PhotosPickerItem?
  @State private var showFileImporter = false
  @State private var loadTask: Task<Void, Never>?

  private var picked: UIImage? { upload ? uploaded : shown }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Button(action: cancel) { Image(systemName: "xmark").font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44) }
          .accessibilityLabel("Close")
          .accessibilityIdentifier("timeline.matchClose")
        Spacer()
      }
      .foregroundStyle(VA.text).padding(.horizontal, 8)
      Color.black.overlay { if let picked { Image(uiImage: picked).resizable().scaledToFit() } }
        .frame(maxHeight: .infinity)
        .accessibilityElement()
        .accessibilityLabel(picked == nil ? "No reference yet" : "The reference")
        .accessibilityIdentifier("timeline.matchReference")
      HStack(spacing: 40) {
        tab("Select from video", on: !upload) { upload = false }
        tab("Upload", on: upload) { upload = true }
      }
      .padding(.top, 14)
      Group {
        if upload {
          HStack(spacing: 14) {
            PhotosPicker(selection: $item, matching: .images) {
              Label(uploaded == nil ? "From Photos" : "Another Photo", systemImage: "photo.on.rectangle")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(VA.card, in: RoundedRectangle(cornerRadius: 8))
            }
            .foregroundStyle(VA.text)
            .accessibilityIdentifier("timeline.matchUpload")

            Button { showFileImporter = true } label: {
              Label("From Files…", systemImage: "folder")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(VA.card, in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .foregroundStyle(VA.text)
            .accessibilityIdentifier("timeline.matchUploadFiles")
          }
        } else {
          VStack(spacing: 6) {
            Slider(value: $t, in: 0...max(0.1, duration)) { editing in if !editing { load(immediate: true) } }
              .tint(VA.gold)
              .accessibilityLabel("Frame")
              .accessibilityIdentifier("timeline.matchFrame")
              .onChange(of: t) { _, _ in load(immediate: false) }
            Text("Slide to choose a frame as the colour reference.").font(.footnote).foregroundStyle(VA.dim)
          }
          .padding(.horizontal, 24)
        }
      }
      .frame(height: 80)
      Button { if let picked { apply(picked) } } label: {
        Text("Apply").font(.headline).foregroundStyle(.black).padding(.horizontal, 44).padding(.vertical, 12)
          .background(picked == nil ? VA.gold.opacity(0.4) : VA.gold, in: RoundedRectangle(cornerRadius: 6))
      }
      .disabled(picked == nil)
      .accessibilityIdentifier("timeline.matchApply")
      .padding(.bottom, 24)
    }
    .background(VA.bg.ignoresSafeArea())
    .preferredColorScheme(nil)
    .task { load(immediate: true) }
    .onDisappear { loadTask?.cancel(); loadTask = nil }
    .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.image]) { result in
      guard case .success(let url) = result else { return }
      Task {
        let img: UIImage? = await Task.detached(priority: .userInitiated) {
          let scoped = url.startAccessingSecurityScopedResource()
          defer { if scoped { url.stopAccessingSecurityScopedResource() } }
          guard let data = try? Data(contentsOf: url) else { return nil }
          return UIImage(data: data)
        }.value
        if let img { uploaded = img }
      }
    }
    .onChange(of: item) {
      guard let item else { return }
      Task { if let d = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: d) { uploaded = img } }
    }
  }

  private func load(immediate: Bool) {
    loadTask?.cancel()
    let target = t
    loadTask = Task {
      if !immediate {
        try? await Task.sleep(for: .milliseconds(55))
        guard !Task.isCancelled else { return }
      }
      let img = await frame(target)
      guard !Task.isCancelled else { return }
      shown = img
    }
  }

  private func tab(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(on ? VA.text : VA.dim)
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) { if on { Capsule().fill(VA.text).frame(width: 18, height: 2) } }
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
  }
}
