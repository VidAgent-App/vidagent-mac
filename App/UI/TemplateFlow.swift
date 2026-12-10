// What the template screens ask for, in one place: the person's templates as the screens show them (`TemplateShelf`),
// and Use template from start to finish (`TemplateUse`): a new video, the media picker with the template's slots along
// the bottom (ReplacePicker with `slots`, TemplateSlots.swift), the video made from the picks, and that video opened
// in the editor. The templates themselves, saving one, filling one and the best moments are
// the engine's: the shelf only passes them on.
import SwiftUI
import VideoAgentCore

/// The person's templates as the screens read them, from the engine's library (TemplateLibrary, App/Templates.swift).
@MainActor @Observable final class TemplateShelf {
  static let shared = TemplateShelf()
  private var library: TemplateLibrary { .shared }
  /// The templates as tiles, newest first.
  var cards: [TemplateCard] { library.templates.map(TemplateCard.init) }
  /// A template whose page is wanted from somewhere else (Save as template's Open template):
  /// home goes to Templates, and the page there opens it and clears this.
  var show: String? {
    didSet { if show == nil { showSceneID = nil } }
  }
  /// Originating `UIWindowScene` identifier for `show` so multi-window Mac sessions only navigate the requesting window.
  var showSceneID: String?

  func requestShow(_ id: String, sceneID: String? = nil) {
    showSceneID = sceneID ?? FrontProbe.keyUserSceneID()
    show = id
  }

  func card(_ id: String) -> TemplateCard? { library.item(id).map(TemplateCard.init) }

  /// Whether a video can be saved as a template: it has an edit (a new video with nothing cut yet has nothing to keep).
  func canSave(_ store: ProjectStore) -> Bool { store.hasEdit }

  /// The templates read again (the page showing, one saved, renamed or deleted).
  func refresh() { library.refresh() }

  @discardableResult func rename(_ id: String, to name: String) -> Bool {
    let ok = library.rename(id, to: name)
    library.refresh()
    return ok
  }

  func delete(_ id: String) {
    _ = library.delete(id)
    library.refresh()
  }

  /// Save as template: the video's saved edit kept as a template under `name`. `progress` 0…1 as it's made.
  /// `edit`: the edit on screen in the editor (nil: the video's saved edit).
  func save(_ store: ProjectStore, name: String, edit: [String: Any]? = nil, progress: @escaping @MainActor (Double) -> Void) async throws -> TemplateCard {
    let item = try await library.save(from: store, title: name, edit: edit, progress: progress)
    library.refresh()
    return TemplateCard(item)
  }

  /// A template filled with a pick for each slot: a new video, its name.
  func fill(_ card: TemplateCard, picks: [TemplatePick]) async throws -> String {
    try await library.fill(card.id, picks: picks)
  }

  /// The best moments for a template's slots as they're filled now: where each video's part should start, by slot
  /// number, from what the device already knows of the clips (`store`'s analysis of its own; the Photos library's have
  /// none yet, so their part sits in their middle). VideoTemplate.suggest, so a clip filling two slots gets a part of
  /// its own for each.
  func bestMoments(_ card: TemplateCard, _ asks: [TemplateMomentAsk], in store: ProjectStore) -> [Int: Double] {
    guard let item = library.item(card.id) else { return [:] }
    let filling: [(slot: VideoTemplate.Slot, clip: VideoTemplate.Candidate)] = asks.compactMap { a in
      guard let slot = item.slots.first(where: { $0.number == a.slot }) else { return nil }
      return (slot, VideoTemplate.Candidate(id: a.source, photo: a.photo, duration: a.duration, analysis: store.analysis(for: a.source)))
    }
    return Dictionary(VideoTemplate.suggest(filling).map { ($0.slot, $0.start) }, uniquingKeysWith: { a, _ in a })
  }
}

extension TemplateCard {
  init(_ item: TemplateItem) {
    self.init(id: item.id, name: item.title, seconds: item.duration,
              slots: item.slots.map { TemplateSlotInfo(id: $0.number, seconds: $0.seconds, footage: $0.footage) },
              cover: item.cover, preview: item.preview, created: item.template.created)
  }
}

/// Use template: a new video is made and the media picker comes up over the page with the template's slots; Next makes
/// the video from the picks and opens it in the editor. ✕ in the picker leaves the new video blank (a blank video isn't
/// listed, and goes when another opens).
struct TemplateUse: ViewModifier {
  let library: ProjectLibrary
  /// The template to use, set by the page: taken (and cleared) as the picker comes up.
  @Binding var asked: TemplateCard?
  var sceneID: String? = nil
  var onOpenProject: ((String) -> Void)? = nil
  @State private var session: Session?
  @State private var making = false
  @State private var problem: String?

  struct Session: Identifiable {
    let id = UUID()
    let card: TemplateCard
    let store: ProjectStore
    let filling: TemplateSlotFilling
    let folderIdentity: String
  }

  func body(content: Content) -> some View {
    content
      .onChange(of: asked, initial: true) { _, card in
        guard let card else { return }
        asked = nil
        begin(card)
      }
      .sheet(item: $session) { s in picker(s).macSheet(big: true) }
  }

  private func begin(_ card: TemplateCard) {
    guard session == nil else { return }
    guard let name = library.createProjectForScene() else { return }   // (never falls back to an existing project)
    let store = library.store(name)
    guard let folderID = ProjectLibrary.folderIdentity(at: store.dir) else { return }
    session = Session(card: card, store: store, filling: TemplateSlotFilling(slots: card.slots), folderIdentity: folderID)
  }

  private func picker(_ s: Session) -> some View {
    ReplacePicker(store: s.store, length: 0, adding: true, slots: s.filling,
                  slotsDone: { picks in make(s, picks) },
                  bestMoments: { TemplateShelf.shared.bestMoments(s.card, $0, in: s.store) },
                  done: { _ in }, cancel: {
                    if !making {
                      session = nil
                      if !s.store.hasEdit {
                        _ = library.delete(s.store.name, stay: true, expectedFolderIdentity: s.folderIdentity)
                      }
                    }
                  })
      .overlay {
        if making {
          ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            VStack(spacing: 12) {
              ProgressView().tint(.white)
              Text("Making your video…").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            }
          }
          .accessibilityElement(children: .combine)
          .accessibilityIdentifier("template.making")
        }
      }
      .alert("Couldn't make the video", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
        Button("OK", role: .cancel) { problem = nil }
      } message: { Text(problem ?? "") }
  }

  /// Next: the template filled with the picks, a new video, opened in the editor. The video the picker worked in (made
  /// for it a moment ago, never edited) goes again unless it is that video: it held only what was picked, now copied.
  private func make(_ s: Session, _ picks: [TemplatePick]) {
    guard !making else { return }
    making = true
    Task {
      do {
        let name = try await TemplateShelf.shared.fill(s.card, picks: picks)
        TemplateQuick.startIn(library.store(name), template: s.card.id)
        FirstRun.openInEditor(name, sceneID: sceneID)     // (the video's page opens the editor as it first shows in this window)
        session = nil
        if let onOpenProject {
          onOpenProject(name)
        } else {
          library.open(name)
          library.atHome = false
        }
        if s.store.name != name, !s.store.hasEdit {
          _ = library.delete(s.store.name, stay: true, expectedFolderIdentity: s.folderIdentity)
        }
        library.refresh()
      } catch {
        problem = error.localizedDescription
      }
      making = false
    }
  }
}

extension View {
  /// Use template, from a page that lists templates: set `asked` to start it.
  func templateUse(_ asked: Binding<TemplateCard?>, library: ProjectLibrary, sceneID: String? = nil, onOpenProject: ((String) -> Void)? = nil) -> some View {
    modifier(TemplateUse(library: library, asked: asked, sceneID: sceneID, onOpenProject: onOpenProject))
  }
}
