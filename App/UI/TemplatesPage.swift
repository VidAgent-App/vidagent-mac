// Your templates: a template is one of your finished videos with its clips taken out, leaving numbered slots; its cuts,
// texts, effects and music stay. Templates is a row of the sidebar beside Projects and Explore. Tiles: the cover, the
// name, the length and the number of clips. A tile opens the template's page (it playing, its name, length and clips,
// and Use template); its ⋯ renames or deletes it. Use template opens the media picker with the slots along the bottom
// (TemplateSlots.swift), then the timeline editor on the new video. Templates are kept in the library folder on this
// device. Not here yet: sharing a template.
import SwiftUI
import AVFoundation
import VideoAgentCore

/// A template as the screens show it.
struct TemplateCard: Identifiable, Equatable {
  let id: String
  var name: String
  /// How long the finished video runs.
  var seconds: Double
  var slots: [TemplateSlotInfo]
  /// Its picture, and a video of it to play (nil: only the picture).
  var cover: URL?
  var preview: URL?
  var created = Date()
  /// "3 clips", as its tile and page say.
  var clipsLine: String { slots.count == 1 ? "1 clip" : "\(slots.count) clips" }
  /// "0:09", as a video's length is written on its tiles.
  var lengthLine: String { MediaLength.time(seconds) }
}

/// A tile: the cover with its length and number of clips on it, the name under it.
struct TemplateTile: View {
  let card: TemplateCard
  /// The editor's panel: four across, so smaller words and corners.
  var small = false
  var body: some View {
    VStack(alignment: .leading, spacing: small ? 4 : 7) {
      Color.clear
        .aspectRatio(3.0 / 4, contentMode: .fit)
        .overlay { TemplateCover(card: card) }
        .clipShape(RoundedRectangle(cornerRadius: small ? 8 : 14))
        .overlay(alignment: .bottomLeading) {
          HStack(spacing: small ? 4 : 6) {
            Label(card.lengthLine, systemImage: "clock")
            Label("\(card.slots.count)", systemImage: "square.on.square")
          }
          .labelStyle(TightLabel())
          .font(.system(size: small ? 9 : 11, weight: .semibold).monospacedDigit()).foregroundStyle(.white)
          .padding(.horizontal, small ? 4 : 7).padding(.vertical, small ? 2 : 4)
          .background(.black.opacity(0.6), in: Capsule())
          .padding(small ? 4 : 8)
        }
      Text(card.name).font(small ? .caption2.weight(.semibold) : .subheadline.weight(.semibold)).foregroundStyle(VA.text).lineLimit(1)
      if !small { Text("\(card.lengthLine) · \(card.clipsLine)").font(.caption).foregroundStyle(VA.dim).lineLimit(1) }
    }
    .contentShape(Rectangle())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(card.name)
    .accessibilityValue("\(card.lengthLine), \(card.clipsLine)")
  }

  /// An icon and its word close together, as on a small chip.
  private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
      HStack(spacing: 2) { configuration.icon; configuration.title }
    }
  }
}

/// A template's picture: decoded off-main with shared caching so template grids scroll smoothly at 60fps.
struct TemplateCover: View {
  let card: TemplateCard
  @State private var image: UIImage?
  var body: some View {
    ZStack {
      MacTheme.panelBg
      if let image {
        Image(uiImage: image).resizable().scaledToFill().allowsHitTesting(false)
      } else {
        Image(systemName: "rectangle.stack").font(.title2).foregroundStyle(VA.dim)
      }
    }
    .clipped()
    .allowsHitTesting(false)
    .task(id: card.cover) {
      guard let cover = card.cover else { image = nil; return }
      if let hit = AsyncImageThumbCache.cache.object(forKey: cover.path as NSString) {
        image = hit
        return
      }
      image = await AsyncImageThumbCache.load(url: cover)
    }
  }
}

/// The Templates page: the person's templates as tiles; a search once there are a few; how to make one when they have
/// none.
struct TemplatesPage: View {
  /// A template to use: the media picker with its slots comes up (TemplateUse).
  let use: (TemplateCard) -> Void
  /// Whether the page shows its title.
  var showsTitle = false
  private var shelf: TemplateShelf { .shared }
  @State private var query = ""
  private struct OpenTemplate: Identifiable {
    let card: TemplateCard
    var id: String { card.id }
  }
  @State private var open: OpenTemplate?
  @State private var renaming: TemplateCard?
  @State private var newName = ""
  @State private var deleting: TemplateCard?
  /// Use template, Rename or Delete was tapped on a template's page: done once the page's sheet has gone (an alert or a
  /// question asked while it closes isn't shown).
  @State private var useAfterPage: TemplateCard?
  @State private var renameAfterPage: TemplateCard?
  @State private var deleteAfterPage: TemplateCard?
  @State private var front = FrontProbe()

  private var shown: [TemplateCard] { shelf.cards.filter { ExploreSearch.matches(query, [$0.name]) } }
  private var total: Int { shelf.cards.count }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 8) {
        if showsTitle { Text("Templates").font(.title.bold()).foregroundStyle(VA.text) }
        else if !shelf.cards.isEmpty {
          Text("\(shelf.cards.count) \(shelf.cards.count == 1 ? "template" : "templates")").font(.headline).foregroundStyle(VA.text)
        }
        Spacer()
      }
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
      if total > 4 { ExploreSearchField(text: $query, prompt: "Search \(total) templates") }
      if !query.isEmpty && shown.isEmpty {
        ExploreNoResults(what: "templates")
      } else {
        yoursSection
      }
    }
    .background { FrontProbeView(probe: front, onSceneChange: { _ in showAsked() }) }
    .onAppear { shelf.refresh(); showAsked() }
    .onChange(of: shelf.show) { showAsked() }
    .sheet(item: $open, onDismiss: {
      if let card = useAfterPage { useAfterPage = nil; use(card) }
      if let card = renameAfterPage { renameAfterPage = nil; newName = card.name; renaming = card }
      if let card = deleteAfterPage { deleteAfterPage = nil; deleting = card }
    }) { item in
      let card = item.card
      TemplateDetail(card: shelf.card(card.id) ?? card, use: { useAfterPage = shelf.card(card.id) ?? card; open = nil },
                     rename: { renameAfterPage = card; open = nil }, delete: { deleteAfterPage = card; open = nil })
        .presentationDetents([.large])
        .macSheet(big: true)
    }
    .alert("Rename template", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
      TextField("Template name", text: $newName)
        .accessibilityIdentifier("template.rename.field")
      Button("Cancel", role: .cancel) { renaming = nil }
      Button("Save") { if let card = renaming { shelf.rename(card.id, to: newName) }; renaming = nil }
        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    .confirmationDialog("Delete “\(deleting?.name ?? "this template")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                        titleVisibility: .visible) {
      Button("Delete template", role: .destructive) { if let card = deleting { shelf.delete(card.id) }; deleting = nil }
        .accessibilityIdentifier("template.delete.confirm")
      Button("Cancel", role: .cancel) { deleting = nil }
    } message: { Text("The template is removed from VidAgent. Videos you made with it stay as they are.") }
  }

  /// A template asked for from somewhere else (Save as template's Open template, a Discard in the editor): its page opens
  /// strictly in the originating window.
  private func showAsked() {
    guard let id = shelf.show else { return }
    // Wait until FrontProbeView attaches in multi-window Mac sessions so an already-open Templates window
    // can never steal or clear another window's request.
    if FrontProbe.userSceneIDs().count > 1 && front.sceneID == nil { return }
    guard front.matchesTargetScene(shelf.showSceneID) else { return }
    shelf.refresh()
    guard let card = shelf.card(id) else { return }
    shelf.show = nil
    open = OpenTemplate(card: card)
  }

  private var grid: [GridItem] { [GridItem(.adaptive(minimum: 190), spacing: 12)] }   // balanced cards, as many across as fit

  private var yoursSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      if shelf.cards.isEmpty {
        empty
      } else if !shown.isEmpty {
        LazyVGrid(columns: grid, spacing: 18) { ForEach(shown) { card in tile(card) } }
      }
    }
  }

  private func tile(_ card: TemplateCard) -> some View {
    Button { open = OpenTemplate(card: card) } label: { TemplateTile(card: card) }
      .buttonStyle(.plain)
      .accessibilityIdentifier("template.tile.\(card.name)")
      .contextMenu {
        Button("Rename", systemImage: "pencil") { newName = card.name; renaming = card }
        Button("Delete template", systemImage: "trash", role: .destructive) { deleting = card }
      }
      // (a ⋯ on the cover too: a right-click isn't found by everyone)
      .overlay(alignment: .topTrailing) {
        Menu {
          Button("Rename", systemImage: "pencil") { newName = card.name; renaming = card }
            .accessibilityIdentifier("template.tile.rename")
          Button("Delete template", systemImage: "trash", role: .destructive) { deleting = card }
            .accessibilityIdentifier("template.tile.delete")
        } label: {
          Image(systemName: "ellipsis").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
            .frame(width: 30, height: 30).background(.black.opacity(0.6), in: Circle())
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Options for \(card.name)")
        .accessibilityIdentifier("template.options.\(card.name)")
      }
  }

  private var empty: some View {
    VStack(spacing: 10) {
      Image(systemName: "rectangle.stack.badge.plus").font(.system(size: 34)).foregroundStyle(VA.dim)
      Text("No templates yet").font(.headline).foregroundStyle(VA.text)
      Text("Open a video you've edited, click ⋯ and choose Save as template. Its cuts, texts, effects and music are kept, and its clips become slots to fill with new ones.")
        .font(.subheadline).foregroundStyle(VA.dim).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 420)
    }
    .frame(maxWidth: .infinity).padding(.top, 50).padding(.horizontal, 12)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("templates.empty")
  }
}

/// A template's page: it playing, its name, its length and clips, the slots it has, and Use template.
struct TemplateDetail: View {
  let card: TemplateCard
  let use: () -> Void
  let rename: () -> Void
  let delete: () -> Void
  @Environment(\.dismiss) private var dismiss
  /// The preview's sound turned off with its speaker button (it plays with sound when the page opens).
  @State private var quiet = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        HStack {
          Menu {
            Button("Rename", systemImage: "pencil", action: rename)
            Button("Delete template", systemImage: "trash", role: .destructive, action: delete)
          } label: {
            Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(VA.text)
              .frame(width: 38, height: 38).background(VA.card, in: Circle())
              .frame(minWidth: 44, minHeight: 44)
          }
          .accessibilityLabel("Template options")
          .accessibilityIdentifier("template.page.options")
          Spacer()
          Button("Done") { dismiss() }.foregroundStyle(VA.accent).frame(minHeight: 44)
            .accessibilityIdentifier("template.page.done")
        }
        Color.clear.aspectRatio(9.0 / 16, contentMode: .fit).frame(maxWidth: 196)
          .overlay { previewArea }
          .clipShape(RoundedRectangle(cornerRadius: 18))
          .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(VA.ink.opacity(0.12)))
          .frame(maxWidth: .infinity)
          .accessibilityElement(children: .contain)          // (its speaker button is reached inside it)
          .accessibilityLabel("Preview of \(card.name)")
          .accessibilityIdentifier("template.page.preview")
        VStack(alignment: .leading, spacing: 6) {
          Text(card.name).font(.title2.bold()).foregroundStyle(VA.text)
            .accessibilityIdentifier("template.page.name")
          Text("\(card.lengthLine) · \(card.clipsLine)").font(.subheadline).foregroundStyle(VA.dim)
            .accessibilityIdentifier("template.page.facts")
        }
        // what it asks for: each slot and how long it runs
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 6) {
            ForEach(card.slots) { slot in
              Text("\(slot.id) · \(slot.label)").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(VA.text)
                .padding(.horizontal, 10).padding(.vertical, 5).background(VA.card, in: Capsule())
            }
          }
        }
        .accessibilityLabel("Slots")
        Text("Pick a clip or photo for each slot. Each starts on its best moment, and you can change anything after.")
          .font(.caption).foregroundStyle(VA.dim).frame(maxWidth: .infinity).multilineTextAlignment(.center)
      }
      .padding(20)
      .frame(maxWidth: 560).frame(maxWidth: .infinity)
    }
    // Pinned action bar so Use template is always visible without scrolling.
    .safeAreaInset(edge: .bottom, spacing: 0) {
      Button(action: use) {
        Label("Use template", systemImage: "plus")
          .font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 14)
          .background(VA.gold, in: Capsule())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("template.use")
      .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 14)
      .frame(maxWidth: 560).frame(maxWidth: .infinity)
      .background(VA.bg.ignoresSafeArea(edges: .bottom))
      .overlay(alignment: .top) { Rectangle().fill(VA.line).frame(height: 1) }
    }
    .background(VA.bg.ignoresSafeArea())
  }

  /// It playing over its cover; the cover alone when it has no video.
  @ViewBuilder private var previewArea: some View {
    if let v = card.preview {
      // (with its sound: the music is part of a template; the speaker turns it off)
      ZStack(alignment: .bottomTrailing) {
        TemplateCover(card: card)
        LoopingPreview(url: v, sound: !quiet)
        Button { quiet.toggle() } label: {
          Image(systemName: quiet ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white).frame(width: 34, height: 34).background(.black.opacity(0.45), in: Circle())
            .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(quiet ? "Turn sound on" : "Turn sound off")
        .accessibilityIdentifier("template.page.sound")
      }
    } else {
      TemplateCover(card: card)
    }
  }
}

/// Save as template (a video's ⋯ menu, and the editor's): a name, then its progress, then that it's saved with a way
/// to open it. Only for a video that has an edit.
struct TemplateSaveSheet: View {
  let store: ProjectStore
  /// The edit on screen, from inside the editor (nil: the video's saved edit).
  var edit: (() -> [String: Any]?)? = nil
  /// Open template: the sheet has gone, and the template's page is wanted (the caller goes to Templates).
  let opened: (TemplateCard) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var phase = Phase.naming
  @State private var job: Task<Void, Never>?
  @FocusState private var typing: Bool
  enum Phase: Equatable { case naming, saving(Double), saved(TemplateCard), failed(String) }

  var body: some View {
    VStack(spacing: 18) {
      HStack {
        if case .saved = phase { Color.clear.frame(width: 60, height: 44) } else {
          Button("Cancel") { job?.cancel(); dismiss() }.foregroundStyle(VA.dim).frame(minHeight: 44)
            .accessibilityIdentifier("template.save.cancel")
        }
        Spacer()
        Text("Save as template").font(.headline).foregroundStyle(VA.text)
        Spacer()
        Color.clear.frame(width: 60, height: 44)
      }
      switch phase {
      case .naming, .failed:
        VStack(alignment: .leading, spacing: 12) {
          Text("Keeps this video's cuts, texts, effects and music. Its clips become slots to fill with new ones.")
            .font(.subheadline).foregroundStyle(VA.dim).fixedSize(horizontal: false, vertical: true)
          TextField("Template name", text: $name)
            .textFieldStyle(.plain).foregroundStyle(VA.text).tint(VA.gold).focused($typing)
            .padding(.horizontal, 14).frame(minHeight: 48)
            .background(VA.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .onSubmit { save() }
            .accessibilityIdentifier("template.save.name")
          if case .failed(let why) = phase {
            Label(why, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
              .fixedSize(horizontal: false, vertical: true)
              .accessibilityIdentifier("template.save.problem")
          }
          Button(action: save) {
            Text("Save").font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 14).background(VA.gold, in: Capsule())
          }
          .buttonStyle(.plain)
          .disabled(trimmed.isEmpty)
          .opacity(trimmed.isEmpty ? 0.4 : 1)
          .accessibilityIdentifier("template.save.save")
        }
      case .saving(let p):
        VStack(spacing: 12) {
          ProgressView(value: min(max(p, 0), 1)).tint(VA.gold)
            .accessibilityIdentifier("template.save.progress")
          Text("Saving your template… \(Int(p * 100))%").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(VA.text)
          Text("On this Mac").font(.footnote).foregroundStyle(VA.dim)
        }
        .padding(.top, 20)
      case .saved(let card):
        VStack(spacing: 14) {
          Image(systemName: "checkmark.circle.fill").font(.system(size: 40)).foregroundStyle(VA.accent)
          Text("Saved to your templates").font(.title3.bold()).foregroundStyle(VA.text)
            .accessibilityIdentifier("template.save.saved")
          Text("“\(card.name)” · \(card.lengthLine) · \(card.clipsLine)").font(.subheadline).foregroundStyle(VA.dim)
            .multilineTextAlignment(.center)
          Button { dismiss(); opened(card) } label: {
            Text("Open template").font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 14).background(VA.gold, in: Capsule())
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("template.save.open")
          Button { dismiss() } label: {
            Text("Done").font(.headline).foregroundStyle(VA.text).frame(maxWidth: .infinity).padding(.vertical, 14).background(VA.card, in: Capsule())
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("template.save.done")
        }
      }
      Spacer(minLength: 0)
    }
    .padding(20)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .background(VA.bg.ignoresSafeArea())
    .interactiveDismissDisabled({ if case .saving = phase { true } else { false } }())
    .onAppear {
      if name.isEmpty { name = store.title == "Untitled video" ? "" : store.title }
      #if DEBUG
      if !ProcessInfo.processInfo.arguments.contains("-uiPreview") { typing = true }   // (a UI test types into it itself)
      #else
      typing = true
      #endif
    }
    .onDisappear { job?.cancel() }
  }

  private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

  private func save() {
    guard !trimmed.isEmpty, job == nil else { return }
    typing = false
    phase = .saving(0)
    job = Task {
      do {
        let card = try await TemplateShelf.shared.save(store, name: trimmed, edit: edit?()) { p in
          if case .saving = phase { phase = .saving(p) }
        }
        if !Task.isCancelled { phase = .saved(card) }
      } catch {
        if !Task.isCancelled { phase = .failed(error.localizedDescription) }
      }
      job = nil
    }
  }
}

extension View {
  /// Save as template's sheet over a video's page or the editor.
  func templateSaveSheet(_ shown: Binding<Bool>, store: ProjectStore, edit: (() -> [String: Any]?)? = nil, opened: @escaping (TemplateCard) -> Void) -> some View {
    sheet(isPresented: shown) {
      TemplateSaveSheet(store: store, edit: edit, opened: opened)
        .presentationDetents([.height(400)])
        .macSheet(short: true)
    }
  }
}
