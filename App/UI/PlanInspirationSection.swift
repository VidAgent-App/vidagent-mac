import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct PlanInspirationSection: View {
  let store: ProjectStore
  @State private var photos: [PhotosPickerItem] = []
  @State private var pickingFiles = false
  @State private var importing = false
  @State private var problem: String?
  @State private var removing: String?
  @FocusState private var editing: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text("Creative brief").font(.headline)
        Spacer()
        if editing != nil {
          Button("Done") { editing = nil }.foregroundStyle(VA.gold).frame(minHeight: 44)
            .accessibilityIdentifier("plan-brief-done")
        }
      }
      editor("Describe the idea, mood, audience, and what you want people to feel.", id: "brief", text: Binding(
        get: { store.settings.creativeBrief }, set: { store.updateCreativeBrief($0) }))
        .accessibilityLabel("Creative brief").accessibilityIdentifier("plan-creative-brief")
      Text("Inspiration").font(.headline)
      Text("Add photos, videos, or screen recordings and note what you like about each one.")
        .font(.subheadline).foregroundStyle(VA.dim)
      ForEach(store.settings.inspiration) { ref in
        if let clip = store.clips.first(where: { $0.id == ref.id }) {
          VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
              Color.clear.frame(width: 48, height: 64).overlay { MediaThumb(url: clip.file) }
                .clipShape(RoundedRectangle(cornerRadius: 8))
              VStack(alignment: .leading, spacing: 3) {
                Text(clip.file.deletingPathExtension().lastPathComponent).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text("Inspiration only")
                  .font(.caption).foregroundStyle(VA.dim)
              }
              Spacer(minLength: 0)
              Button { removing = ref.id } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44)
              }.buttonStyle(.plain).foregroundStyle(VA.dim)
                .accessibilityLabel("Remove inspiration \(clip.id)")
            }
            HStack {
              Text("What do you like about it?").font(.subheadline.weight(.medium))
              Spacer()
              if editing == ref.id {
                Button("Done") { editing = nil }.foregroundStyle(VA.gold).frame(minHeight: 44)
              }
            }
            editor("What do you like about it? For example: the pacing, colors, or sound on each transition.", id: ref.id,
                   text: Binding(get: { store.settings.inspiration.first { $0.id == ref.id }?.note ?? "" },
                                 set: { store.updateInspirationNote(ref.id, $0) }))
              .accessibilityLabel("Notes for \(clip.id)").accessibilityIdentifier("plan-reference-note-\(ref.id)")
          }
          Divider()
        }
      }
      HStack(spacing: 16) {
        PhotosPicker(selection: $photos, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current) {
          Label("Photos", systemImage: "photo.on.rectangle")
        }
        Button { pickingFiles = true } label: { Label("Files", systemImage: "folder") }
        if importing { ProgressView() }
      }
      .font(.subheadline.weight(.semibold)).tint(VA.gold).disabled(importing)
      .frame(minHeight: 44)
      if let problem { Text(problem).font(.caption).foregroundStyle(.red).accessibilityIdentifier("inspiration-import-error") }
      Text("References stay in this project for you and your AI on this Mac to look at. They aren't put in the video.")
        .font(.caption).foregroundStyle(VA.dim)
    }
    .foregroundStyle(VA.text).padding(14)
    .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.image, .movie], allowsMultipleSelection: true) { result in
      switch result {
      case .success(let urls):
        problem = nil
        for url in urls where store.importFile(url, asInspiration: true) == nil { problem = "Some references couldn't be imported. Try those files again." }
      case .failure(let error): problem = error.localizedDescription
      }
    }
    .onChange(of: photos) { _, items in
      guard !items.isEmpty else { return }
      // Keep the import alive if the person collapses this section or changes tabs.
      Task { @MainActor in
        importing = true; problem = nil
        for item in items {
          if await store.importMovie(item, asInspiration: true) == nil { problem = "Some references couldn't be imported. Try those photos or videos again." }
        }
        photos = []; importing = false
      }
    }
    .alert("Remove inspiration?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { id in
      Button("Remove", role: .destructive) {
        store.removeClip(id)
        removing = nil
      }
      Button("Cancel", role: .cancel) { removing = nil }
    } message: { _ in Text("This removes the imported copy and its note from this project. The original stays in Photos or Files.") }
  }

  private func editor(_ placeholder: String, id: String, text: Binding<String>) -> some View {
    ZStack(alignment: .topLeading) {
      if text.wrappedValue.isEmpty {
        Text(placeholder).foregroundStyle(VA.dim).padding(.horizontal, 5).padding(.vertical, 8).allowsHitTesting(false)
      }
      TextEditor(text: text).scrollContentBackground(.hidden).focused($editing, equals: id).tint(VA.gold)
    }
    .font(.subheadline).frame(height: 100).padding(8)
    .background(VA.bg, in: RoundedRectangle(cornerRadius: 10))
  }
}
