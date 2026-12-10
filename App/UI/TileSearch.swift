// The search and Favorites of Video effects and Animations: a magnifier and a bookmark at the left of the tabs. The
// magnifier opens a field with Cancel, then Recent searches and Suggested searches as chips (words that find something
// among the tiles); results are tiles with no headings, best first: a search reads each tile's name, category and
// search words. Holding a tile keeps it in Favorites ("Added to Favorites" / "Removed from favorites"), kept on this
// device as the filters' are.
import SwiftUI

/// A list of ids kept in one string (an @AppStorage), in the order they were added.
struct KeptList {
  var stored: String
  var ids: [String] { stored.split(separator: ",").map(String.init) }
  func contains(_ id: String) -> Bool { ids.contains(id) }
  /// Adds or takes away `id`; true when it was added.
  @discardableResult
  mutating func toggle(_ id: String) -> Bool {
    var list = ids
    let added = !list.contains(id)
    if added { list.append(id) } else { list.removeAll { $0 == id } }
    stored = list.joined(separator: ",")
    return added
  }
  /// Puts a search first in the recent ones (at most `most`).
  mutating func remember(_ words: String, most: Int = 8) {
    let w = words.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: " ")
    guard !w.isEmpty else { return }
    stored = ([w] + ids.filter { $0.caseInsensitiveCompare(w) != .orderedSame }).prefix(most).joined(separator: ",")
  }
}

/// The search's field and Cancel.
struct TileSearchField: View {
  @Binding var query: String
  let placeholder: String
  let id: String
  let submit: () -> Void
  let cancel: () -> Void
  @FocusState private var focused: Bool

  var body: some View {
    HStack(spacing: 10) {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass").foregroundStyle(VA.dim)
        TextField(placeholder, text: $query).textInputAutocapitalization(.never).autocorrectionDisabled()
          .focused($focused).onSubmit(submit)
          .accessibilityIdentifier("\(id).searchField")
        if !query.isEmpty {
          Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(VA.dim) }
            .buttonStyle(.plain).accessibilityLabel("Clear search")
        }
      }
      .padding(.horizontal, 10).frame(minHeight: 36).background(VA.text.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
      Button("Cancel", action: cancel).foregroundStyle(VA.text).frame(minHeight: 44)
        .accessibilityIdentifier("\(id).searchCancel")
    }
    .font(.subheadline)
    .padding(.horizontal, 16)
    .onAppear { focused = true }
  }
}

/// Before anything's typed: Recent searches (with a way to clear them), then Suggested searches.
struct TileSearchSuggestions: View {
  let recent: [String]
  let trending: [String]
  let id: String
  let pick: (String) -> Void
  let clearRecent: () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      if !recent.isEmpty {
        HStack {
          Text("Recent searches").font(.footnote.weight(.semibold)).foregroundStyle(VA.text)
          Spacer()
          Button(action: clearRecent) { Image(systemName: "trash").font(.footnote).foregroundStyle(VA.dim) }
            .buttonStyle(.plain).accessibilityLabel("Clear recent searches").accessibilityIdentifier("\(id).clearRecent")
        }
        chips(recent, prefix: "recent")
      }
      Text("Suggested searches").font(.footnote.weight(.semibold)).foregroundStyle(VA.text)
      chips(trending, prefix: "trending")
    }
    .padding(.horizontal, 16).padding(.top, 6)
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private func chips(_ words: [String], prefix: String) -> some View {
    WrapLayout(spacing: 8) {
      ForEach(words, id: \.self) { w in
        Button { pick(w) } label: {
          Text(w).font(.footnote).foregroundStyle(VA.text).padding(.horizontal, 11).padding(.vertical, 6)
            .background(VA.text.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("\(id).\(prefix).\(w)")
      }
    }
  }
}

/// A tile's small bookmark mark once it's in Favorites (top right).
struct FavoriteMark: View {
  var body: some View {
    Image(systemName: "bookmark.fill").font(.system(size: 9)).foregroundStyle(VA.gold).padding(4)
      .background(.black.opacity(0.45), in: Circle()).padding(3).accessibilityHidden(true)
  }
}

extension View {
  /// A tile tapped to pick, held to keep in (or take out of) Favorites, as the voice effects' are (TimelineAudio).
  func pickOrKeep(name: String, on: Bool, kept: Bool, id: String, pick: @escaping () -> Void, keep: (() -> Void)?) -> some View {
    self
      .contentShape(Rectangle())
      // The hold is decided first, kept at 0.4 s; a quick tap still picks the moment it ends
      .onLongPressGesture(minimumDuration: 0.4) { keep?() }
      .onTapGesture(perform: pick)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(name)
      .accessibilityValue(kept ? "In Favorites" : "")
      .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
      .accessibilityAction { pick() }
      .accessibilityAction(named: Text(kept ? "Remove from Favorites" : "Add to Favorites")) { keep?() }
      .accessibilityIdentifier(id)
  }
}
