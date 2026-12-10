// The transitions panel for a cut: Dissolve, Fade to black, Dip to white, Slide, Push and Wipe, with Favorites and a
// search by name and by what people call each one (LibrarySearch).
import SwiftUI
import VideoAgentCore

struct TransitionPanel: View {
  let model: TimelineEditorModel
  @State private var tab: String?
  @State private var searching = false
  @State private var query = ""
  @AppStorage("timelineTransitionFavorites") private var favoriteIDs = ""
  @AppStorage("timelineTransitionSearches") private var recentSearches = ""

  static let favoritesTab = "Favorites"
  static let trendingWords = ["dissolve", "fade", "black", "white", "slide", "push", "wipe"]

  private var favorites: KeptList { KeptList(stored: favoriteIDs) }
  private func toggleFavorite(_ kind: String) {
    var f = favorites
    let added = f.toggle(kind)
    favoriteIDs = f.stored
    model.show(added ? "Added to Favorites" : "Removed from Favorites", for: 1.4)
  }

  typealias Kind = (kind: String, name: String, icon: String, words: [String])

  /// The tabs and the kinds in each: the render's kind, its name, the icon shown when there's no preview, and its search
  /// words (what people call it besides its name).
  static let tabsOwn: [(name: String, kinds: [Kind])] = [
    ("Basic", [
      ("fade", "Dissolve", "circle.lefthalf.filled", ["fade", "crossfade", "cross dissolve", "mix", "blend", "soft"]),
      ("dip", "Fade to black", "moon.fill", ["black", "dip", "dip to black", "fade out", "fade in", "dark"]),
      ("flash", "Dip to white", "sun.max.fill", ["white", "dip", "dip to white", "flash", "bright"]),
      ("slide", "Slide", "arrow.right.square", ["slide", "move", "enter", "pan"]),
      ("push", "Push", "rectangle.2.swap", ["push", "slide", "shift", "move"]),
      ("wipe", "Wipe", "rectangle.lefthalf.inset.filled", ["wipe", "reveal", "sweep", "edge"]),
    ]),
  ]

  @MainActor static var tabs: [(name: String, kinds: [Kind])] {
    let extra = EditorHostRuntime.shared.extraTransitionTabs().map { tab in
      (name: tab.title, kinds: tab.items.map { ($0.kind, $0.label, $0.icon, $0.keywords) })
    }
    return extra.isEmpty ? tabsOwn : extra
  }
  @MainActor static var kinds: [Kind] { tabs.flatMap(\.kinds) }
  @MainActor static func name(_ kind: String) -> String { kinds.first { $0.kind == kind }?.name ?? kind }

  @MainActor static func found(_ query: String) -> [Kind] {
    guard !LibrarySearch.isBlank(query) else { return kinds }
    return LibrarySearch.ranked(tabs.flatMap { t in t.kinds.map { (t.name, $0) } }, query) {
      LibrarySearch.Item(name: $0.1.name, category: $0.0, words: $0.1.words)
    }.map(\.1)
  }

  @MainActor static func tab(of kind: String?) -> String {
    tabs.first { $0.kinds.contains { $0.kind == kind } }?.name ?? tabs[0].name
  }

  private func listFor(shown: String) -> [Kind] {
    if searching {
      return LibrarySearch.isBlank(query) ? [] : Self.found(query)
    }
    if shown == Self.favoritesTab {
      return favorites.ids.compactMap { id in Self.kinds.first { $0.kind == id } }
    }
    return Self.tabs.first { $0.name == shown }?.kinds ?? []
  }

  private func rememberSearch() {
    var r = KeptList(stored: recentSearches)
    r.remember(query)
    recentSearches = r.stored
  }

  var body: some View {
    let i = model.transitionCut ?? 0
    let current = model.cut.pieces.indices.contains(i) ? model.cut.pieces[i].transition : nil
    let shown = tab ?? Self.tab(of: current?.kind)
    let list = listFor(shown: shown)
    VStack(spacing: 0) {
      ZStack {
        Text("Transitions").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        HStack {
          Button("Apply to all") { model.setTransitionEverywhere() }
            .font(.caption.weight(.medium)).foregroundStyle(current == nil ? VA.dim : VA.text)
            .disabled(current == nil)
            .accessibilityIdentifier("timeline.transitionAll")
          Spacer()
          Button { model.closeTransition() } label: {
            Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
          }
          .accessibilityLabel("Done")
          .accessibilityIdentifier("timeline.transitionDone")
        }
      }
      .padding(.horizontal, 12)
      if searching {
        TileSearchField(query: $query, placeholder: "Search transitions", id: "timeline.transitions",
                        submit: { rememberSearch() }, cancel: { searching = false; query = "" })
      } else {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 16) {
            Button { searching = true } label: { Image(systemName: "magnifyingglass").font(.caption).frame(minWidth: 28, minHeight: 28) }
              .buttonStyle(.plain).foregroundStyle(VA.text)
              .accessibilityLabel("Search transitions")
              .accessibilityIdentifier("timeline.transitions.search")
            ForEach(Self.tabs, id: \.name) { t in
              Button { tab = t.name } label: {
                Text(t.name).font(.caption.weight(shown == t.name ? .semibold : .regular)).foregroundStyle(shown == t.name ? VA.text : VA.dim)
                  .padding(.vertical, 6)
                  .overlay(alignment: .bottom) { if shown == t.name { Rectangle().fill(VA.gold).frame(height: 2) } }
              }
              .buttonStyle(.plain)
              .accessibilityAddTraits(shown == t.name ? .isSelected : [])
              .accessibilityIdentifier("timeline.transitionTab." + t.name)
            }
          }
          .padding(.horizontal, 16)
        }
      }
      Rectangle().fill(VA.line).frame(height: 1)
      if searching && LibrarySearch.isBlank(query) {
        ScrollView {
          TileSearchSuggestions(recent: KeptList(stored: recentSearches).ids, trending: Self.trendingWords, id: "timeline.transitions",
                                pick: { query = $0; rememberSearch() }, clearRecent: { recentSearches = "" })
            .padding(.vertical, 8)
        }
        .frame(maxHeight: .infinity)
      } else {
        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(spacing: 10) {
            if !searching { tile(nil, "None", "nosign", on: current == nil) }
            ForEach(list, id: \.kind) { k in tile(k.kind, k.name, k.icon, on: current?.kind == k.kind) }
            if searching && list.isEmpty {
              Text("No transitions found").font(.caption).foregroundStyle(VA.dim).frame(height: 71)
                .accessibilityIdentifier("timeline.transitions.noResults")
            }
          }
          .padding(.horizontal, 12).padding(.vertical, 10)
        }
      }
      let cut = model.transitionCut ?? 0, cap = model.cut.transitionCap(cut)
      let shownLength = min(current?.dur ?? TimelineCut.transitionLength, cap)
      HStack(spacing: 10) {
        Text("Duration").font(.caption).foregroundStyle(VA.dim)
        Slider(value: Binding(get: { shownLength },
                              set: { v in if let c = current { model.setTransition(.init(kind: c.kind, dur: min(cap, (v * 10).rounded() / 10)), play: false) } }),
               in: 0.1...max(0.15, cap)) { editing in if !editing { model.playTransition() } }
          .tint(VA.gold)
          .disabled(current == nil || cap <= 0.1)
          .accessibilityIdentifier("timeline.transitionLength")
          .accessibilityValue(String(format: "%.1f seconds, up to %.1f", shownLength, cap))
        Text(String(format: "%.1fs", shownLength)).font(.caption.monospacedDigit()).foregroundStyle(VA.text)
          .frame(width: 34, alignment: .trailing)
          .accessibilityIdentifier("timeline.transitionLengthShown")
      }
      .padding(.horizontal, 16).padding(.vertical, 4)
      Spacer(minLength: 0)
    }
    .background(VA.card)
    .onChange(of: model.transitionCut, initial: true) {
      let j = model.transitionCut ?? 0
      tab = Self.tab(of: model.cut.pieces.indices.contains(j) ? model.cut.pieces[j].transition?.kind : nil)
    }
  }

  private func applyKind(_ kind: String?) {
    if let kind, !EditorHostRuntime.shared.requestAssetAccess(.transition, id: kind, builtIn: true) { return }
    let now = model.cut.pieces.indices.contains(model.transitionCut ?? -1) ? model.cut.pieces[model.transitionCut!].transition : nil
    let cap = model.cut.transitionCap(model.transitionCut ?? 0)
    let dur = now.flatMap { abs($0.dur - min(TimelineCut.defaultLength($0.kind), cap)) < 0.001 ? nil : $0.dur }
    model.setTransition(kind.map { .init(kind: $0, dur: dur ?? min(TimelineCut.defaultLength($0), cap)) })
  }

  private func tile(_ kind: String?, _ name: String, _ icon: String, on: Bool) -> some View {
    Button { applyKind(kind) } label: {
      VStack(spacing: 5) {
        Image(systemName: icon)
          .font(.system(size: 18))
          .foregroundStyle(on ? .black : VA.text)
          .frame(width: 54, height: 54)
          .background(on ? VA.gold : VA.bg)
          .clipShape(RoundedRectangle(cornerRadius: 8))
          .overlay { if on && kind != nil { RoundedRectangle(cornerRadius: 8).stroke(VA.gold, lineWidth: 2.5) } }
        Text(name).font(.system(size: 10)).foregroundStyle(on ? VA.text : VA.dim).lineLimit(1).frame(width: 64)
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(name)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.transition." + (kind ?? "none"))
  }
}
