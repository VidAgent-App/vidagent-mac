// Adjust's Filters tab: search and Favorites (a look held down is kept there, on this device) at the left of the groups
// along the top (first Mine: looks the person imported from .cube files, kept on this device, with Import and Manage),
// Apply to all, a grid of looks (None first), each shown on the clip's own frame, the chosen one outlined; its strength
// on a slider under the grid. A tap is one undo step, and so is each drag of the strength. The looks are ours (Filters,
// in VideoAgentCore).
import SwiftUI
import VideoAgentCore

struct FilterControls: View {
  /// The clip's filter and its strength (0…1).
  let filter: String?
  /// Whether the filter is marked as our built-in one.
  var builtIn = false
  let amount: Double
  /// The clip's frame through a filter (nil: as it is; true: our built-in one of that name), for the thumbnails.
  let thumb: (String?, Bool) -> UIImage?
  /// A filter picked (nil: None), and whether it was our built-in one's tile.
  let pick: (String?, Bool) -> Void
  let setAmount: (Double, Bool) -> Void
  /// Nil: no Apply to all (an overlay's).
  let applyToAll: (() -> Void)?
  /// The person's own looks (MyLooks): Import, the sheet that renames and removes them, and taking one away.
  let mine: [String]
  let importLook: () -> Void
  var manageLooks: () -> Void = {}
  let deleteLook: (String) -> Void
  /// Optional hold-to-compare callback (Before/After preview bypass).
  var onCompare: ((Bool) -> Void)? = nil
  @State private var group = (Filters.groups.first ?? Self.mineGroup)
  @State private var searching = false
  @State private var query = ""
  @AppStorage("timelineFilterFavorites") private var favoriteNames = ""
  static let mineGroup = "Mine", favoritesGroup = "Favorites", myLUTsGroup = "My LUTs"

  private var isMineSelected: Bool {
    group == Self.mineGroup || group == Self.myLUTsGroup
  }

  /// The looks kept in Favorites, by name, on this device. One kept under a filter's name from before a rename shows,
  /// and is kept again, under the name it has now; a look of the person's own by that name stays theirs.
  private var favorites: [String] {
    var seen = Set<String>()
    return favoriteNames.split(separator: "\n").map { n in mine.contains(String(n)) ? String(n) : Filters.shownName(String(n)) ?? String(n) }
      .filter { seen.insert($0).inserted }
  }
  private func toggleFavorite(_ name: String) {
    var f = favorites
    if let i = f.firstIndex(of: name) { f.remove(at: i) } else { f.append(name) }
    favoriteNames = f.joined(separator: "\n")
  }
  /// A tile: a filter's name, and whether it's our built-in one (else one of the person's own looks).
  struct Tile: Hashable { let name: String; let ours: Bool }
  /// The looks the grid shows: what's searched for (in every group), the favorites, or the group's.
  private var shown: [Tile] {
    if searching {
      // By name, group and search words, best first; the person's own looks by name
      let items = Filters.all.map { (Tile(name: $0.name, ours: true), $0.searchItem) } + mine.map { (Tile(name: $0, ours: false), LibrarySearch.Item(name: $0)) }
      return LibrarySearch.ranked(items, query, \.1).map(\.0)
    }
    if group == Self.favoritesGroup {
      return favorites.flatMap { n in (Filters.named(n) != nil ? [Tile(name: n, ours: true)] : []) + (mine.contains(n) ? [Tile(name: n, ours: false)] : []) }
    }
    return Filters.all.filter { $0.group == group }.map { Tile(name: $0.name, ours: true) }
  }

  var body: some View {
    // (tight: a whole row of looks shows under the groups)
    VStack(spacing: 6) {
      if searching {
        HStack(spacing: 10) {
          HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(VA.dim)
            TextField("Search filters", text: $query).textInputAutocapitalization(.never).autocorrectionDisabled()
              .accessibilityIdentifier("timeline.filterSearchField")
          }
          .padding(.horizontal, 10).frame(minHeight: 36).background(VA.text.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
          Button("Cancel") { searching = false; query = "" }.foregroundStyle(VA.text).frame(minHeight: 44)
            .accessibilityIdentifier("timeline.filterSearchCancel")
        }
        .font(.subheadline)
        .padding(.horizontal, 16)
      } else {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 18) {
          Button { searching = true } label: { Image(systemName: "magnifyingglass").frame(minWidth: 30, minHeight: 44) }
            .buttonStyle(.plain).foregroundStyle(VA.text)
            .accessibilityLabel("Search filters")
            .accessibilityIdentifier("timeline.filterSearch")
          Button { group = Self.favoritesGroup } label: {
            Image(systemName: group == Self.favoritesGroup ? "bookmark.fill" : "bookmark").frame(minWidth: 30, minHeight: 44)
          }
          .buttonStyle(.plain).foregroundStyle(group == Self.favoritesGroup ? VA.gold : VA.text)
          .accessibilityLabel("Favorites")
          .accessibilityAddTraits(group == Self.favoritesGroup ? .isSelected : [])
          .accessibilityIdentifier("timeline.filterFavorites")
          let tabList = ([Self.mineGroup] + Filters.groups)
          ForEach(tabList, id: \.self) { g in
            Button { group = g } label: {
              Text(g).font(.subheadline.weight(group == g ? .semibold : .regular)).foregroundStyle(group == g ? VA.text : VA.dim)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(group == g ? .isSelected : [])
            .accessibilityIdentifier("timeline.filterGroup." + g)
          }
        }
        .padding(.horizontal, 16)
      }
      }
      HStack(spacing: 12) {
        if let applyToAll {
          Button(action: applyToAll) { Label("Apply to all", systemImage: "square.stack.3d.up").font(.footnote) }
            .foregroundStyle(VA.text)
            .accessibilityIdentifier("timeline.filterApplyAll")
        }
        Spacer()
        if !searching, isMineSelected, !mine.isEmpty {
          Button(action: manageLooks) { Label("Manage", systemImage: "pencil").font(.footnote) }
            .foregroundStyle(VA.text)
            .accessibilityLabel("Manage my looks")
            .accessibilityIdentifier("timeline.filterManage")
        }
      }
      .padding(.horizontal, 16)
      ScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
          if !searching { cell(nil, "None") }
          if !searching, isMineSelected {
            Button(action: importLook) {
              VA.text.opacity(0.08).overlay {
                VStack(spacing: 4) {
                  Image(systemName: "plus").font(.system(size: 20))
                  Text("Import .cube").font(.caption2)
                }
                .foregroundStyle(VA.text)
              }
              .aspectRatio(0.8, contentMode: .fit)
              .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Import a look")
            .accessibilityIdentifier("timeline.filterImport")
            ForEach(mine, id: \.self) { name in
              cell(name, name, ours: false)
                .contextMenu {
                  favoriteButton(name)
                  Button("Rename…", action: manageLooks)
                  Button("Delete look", role: .destructive) { deleteLook(name) }
                }
            }
          } else {
            ForEach(shown, id: \.self) { t in cell(t.name, t.name, ours: t.ours).contextMenu { favoriteButton(t.name) } }
          }
        }
        .padding(.horizontal, 16).padding(.vertical, 4)
        if !searching, group == Self.favoritesGroup, shown.isEmpty {
          Text("Press and hold a filter to add it to Favorites").font(.footnote).foregroundStyle(VA.dim).padding(.top, 8)
        } else if searching, !LibrarySearch.isBlank(query), shown.isEmpty {
          Text("No filters called “\(query)”").font(.footnote).foregroundStyle(VA.dim).padding(.top, 8)
        }
      }
      AdjustSlider(tool: filter == nil ? nil : Adjust.Tool(name: "Strength", key: "filterAmount", centred: false),
                   value: filter == nil ? 0 : (amount * 100).rounded(), id: "timeline.filterStrength") { v, editing in setAmount(v / 100, editing) }
        .frame(height: 36)
        .padding(.horizontal, 20).padding(.bottom, 6)
        .opacity(filter == nil ? 0 : 1)
    }
    .padding(.top, 4)
  }

  private func favoriteButton(_ name: String) -> some View {
    let kept = favorites.contains(name)
    return Button { toggleFavorite(name) } label: {
      Label(kept ? "Remove from Favorites" : "Add to Favorites", systemImage: kept ? "bookmark.slash" : "bookmark")
    }
  }

  private func cell(_ name: String?, _ title: String, ours: Bool = true) -> some View {
    // (a name a look of the person's own shares with ours: theirs unless the filter is marked as ours)
    let shared = name.map { Filters.named($0) != nil && mine.contains($0) } ?? false
    // (an edit saved before one of our filters was renamed names it by its old name: the same tile, ours; a look of the
    // person's own by that old name is theirs, its own tile)
    let on = name.map { Filters.tileShows($0, ours: ours, filter: filter, mine: Set(mine), marked: builtIn) } ?? (filter == nil)
    let locked = name.map { EditorHostRuntime.shared.isAssetLocked(.filter, id: $0, builtIn: ours) } ?? false
    return Button {
      if let name, !EditorHostRuntime.shared.requestAssetAccess(.filter, id: name, builtIn: ours) { return }
      pick(name, ours)
    } label: {
      ZStack(alignment: .bottom) {
        if let name {
          Color.black.overlay { if let img = thumb(name, ours) { Image(uiImage: img).resizable().scaledToFill() } }
          Text(title).font(.caption2).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity).padding(.vertical, 4).background(.black.opacity(0.45))
        } else {
          VA.text.opacity(0.08).overlay { Image(systemName: "nosign").font(.system(size: 22)).foregroundStyle(VA.text) }
        }
      }
      .aspectRatio(0.8, contentMode: .fit)
      .clipShape(RoundedRectangle(cornerRadius: 6))
      .overlay(alignment: .topTrailing) {
        if locked {
          Image(systemName: "lock.fill")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white.opacity(0.9))
            .frame(width: 18, height: 18)
            .background(Color.black.opacity(0.6), in: Circle())
            .padding(4)
        }
      }
      .overlay { RoundedRectangle(cornerRadius: 6).stroke(on ? Color.white : .clear, lineWidth: 2) }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(title)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier(shared && !ours ? "timeline.filter.mine." + title : "timeline.filter." + title)
  }
}
