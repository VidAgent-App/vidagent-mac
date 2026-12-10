// Templates, a sheet over the editor: a search and the templates four across (length, clips, name). A tap plays that
// template in the sheet, over the tiles, and puts Use on its tile; Use opens the slot
// picker with a card over it, "Add clips from project?", and Next puts the filled template at the very start of the main
// track, one undo step ("Add template"): the engine's insertTemplate (App/TemplateEditing.swift). Its clips come in as
// ordinary pieces, each editable; on the desktop timeline they're one block named "Templates" (a Compound clip; Ungroup
// leaves the pieces).
import SwiftUI
import VideoAgentCore

struct MainBarTemplatesPanel: View {
  /// The template whose preview plays, nil for none.
  @Binding var previewing: TemplateCard?
  let use: (TemplateCard) -> Void
  let close: () -> Void
  private var shelf: TemplateShelf { .shared }
  @State private var query = ""

  private var shown: [TemplateCard] { shelf.cards.filter { ExploreSearch.matches(query, [$0.name]) } }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        ExploreSearchField(text: $query, prompt: "Search templates")
        Button(action: close) {
          Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Done")
        .accessibilityIdentifier("timeline.templatesDone")
      }
      .padding(.leading, 12).padding(.trailing, 4).padding(.top, 6)
      if let card = previewing {
        Color.black.aspectRatio(16.0 / 9, contentMode: .fit).frame(maxHeight: 260)
          .overlay { if let v = card.preview { LoopingPreview(url: v).aspectRatio(9.0 / 16, contentMode: .fit) } else { TemplateCover(card: card).aspectRatio(9.0 / 16, contentMode: .fit) } }
          .padding(.horizontal, 12).padding(.top, 8)
      }
      if shelf.cards.isEmpty {
        Text("No templates yet. Open a video you've edited, click ⋯ and choose Save as template.")
          .font(.footnote).foregroundStyle(VA.dim).multilineTextAlignment(.center).padding(24)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .accessibilityIdentifier("timeline.templatesEmpty")
      } else if shown.isEmpty {
        ExploreNoResults(what: "templates")
      } else {
        ScrollView {
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 10) {
            ForEach(shown) { card in tile(card) }
          }
          .padding(.horizontal, 12).padding(.vertical, 10)
        }
      }
    }
    .background(VA.card)
    .onAppear { shelf.refresh() }
  }

  private func tile(_ card: TemplateCard) -> some View {
    let picked = previewing?.id == card.id
    return Button { previewing = picked ? nil : card } label: { TemplateTile(card: card, small: true) }
      .buttonStyle(.plain)
      .accessibilityAddTraits(picked ? .isSelected : [])
      .accessibilityIdentifier("timeline.template.\(card.name)")
      .overlay { if picked { RoundedRectangle(cornerRadius: 8).strokeBorder(VA.gold, lineWidth: 2).padding(-2).allowsHitTesting(false) } }
      .overlay(alignment: .center) {
        if picked {
          Button { use(card) } label: {
            Text("Use").font(.caption.weight(.bold)).foregroundStyle(.black)
              .padding(.horizontal, 14).frame(minHeight: 30).background(VA.gold, in: Capsule())
              .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .offset(y: -10)
          .accessibilityLabel("Use \(card.name)")
          .accessibilityIdentifier("timeline.templateUse")
        }
      }
  }
}

/// Use from Templates: the slot picker on the open video, with its own clips offered on the card, and Next putting
/// the filled template at the start of the video (`insert`).
struct MainBarTemplateUse: View {
  let card: TemplateCard
  let store: ProjectStore
  let insert: ([TemplatePick]) async throws -> Void
  let cancel: () -> Void
  @State private var filling: TemplateSlotFilling
  @State private var making = false
  @State private var problem: String?

  init(card: TemplateCard, store: ProjectStore, insert: @escaping ([TemplatePick]) async throws -> Void, cancel: @escaping () -> Void) {
    self.card = card; self.store = store; self.insert = insert; self.cancel = cancel
    _filling = State(initialValue: TemplateSlotFilling(slots: card.slots))
  }

  var body: some View {
    ReplacePicker(store: store, length: 0, adding: true, slots: filling,
                  slotsDone: { picks in
                    guard !making else { return }
                    making = true
                    Task {
                      do { try await insert(picks) } catch { problem = error.localizedDescription }
                      making = false
                    }
                  },
                  bestMoments: { TemplateShelf.shared.bestMoments(card, $0, in: store) },
                  projectClips: store.clips.filter { $0.kind != .audio }.map(\.id),
                  done: { _ in }, cancel: { if !making { cancel() } })
      .overlay {
        if making {
          ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            VStack(spacing: 12) {
              ProgressView().tint(.white)
              Text("Adding the template…").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            }
          }
          .accessibilityElement(children: .combine)
          .accessibilityIdentifier("template.making")
        }
      }
      .alert("Couldn't add the template", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
        Button("OK", role: .cancel) { problem = nil }
      } message: { Text(problem ?? "") }
  }
}
