// Sound FX's search: the built-in sounds whose name or title has every word typed.
import SwiftUI
import AVFoundation
import VideoAgentCore

struct AudioSearchPage: View {
  /// A built-in sound added.
  let addBuiltin: (String) -> Void
  let cancel: () -> Void
  @State private var query = ""
  @State private var player = FXPlayer()
  @FocusState private var focused: Bool

  /// Searches to try, those that find a built-in sound.
  private var chips: [String] {
    ["typing", "click", "pop", "woosh", "explosion", "boom", "ding", "sparkle", "yay"].filter { c in
      SoundLibrary.names.contains { SoundLibrary.title($0).lowercased().contains(c) || $0.lowercased().contains(c) }
    }
  }

  private var words: [String] { query.lowercased().split(separator: " ").map(String.init) }
  private func has(_ text: String) -> Bool { words.allSatisfy { text.lowercased().contains($0) } }

  private var builtins: [String] {
    guard !words.isEmpty else { return [] }
    return SoundLibrary.names.filter { has(SoundLibrary.title($0)) || has($0) }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        HStack(spacing: 8) {
          Image(systemName: "magnifyingglass").foregroundStyle(VA.dim)
          TextField("Search sound effects", text: $query)
            .focused($focused)
            .foregroundStyle(VA.text)
            .accessibilityIdentifier("audioSearch.field")
          if !query.isEmpty {
            Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(VA.dim) }
              .accessibilityLabel("Clear search")
          }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(VA.card, in: RoundedRectangle(cornerRadius: 10))
        Button("Cancel", action: cancel).foregroundStyle(VA.text).accessibilityIdentifier("audioSearch.cancel")
      }
      .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 8)
      if words.isEmpty {
        if !chips.isEmpty {
          VStack(alignment: .leading, spacing: 12) {
            Text("Try").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
            TrendingChips(names: chips) { query = $0 }
          }
          .padding(.horizontal, 14)
        }
        Spacer()
      } else {
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(builtins, id: \.self) { name in
              FXRow(title: SoundLibrary.title(name), seconds: SoundLibrary.timing[name]?.length ?? 0, playing: player.playing == name, favorite: false,
                    id: "audioSearch.sfx.\(name)",
                    play: { player.toggle(name, url: SoundLibrary.url(name)) },
                    bookmark: nil,
                    add: { addBuiltin(name) })
                .id("builtin-" + name)
            }
            if builtins.isEmpty {
              Text("Nothing like that").font(.subheadline).foregroundStyle(VA.dim).padding(.vertical, 24).accessibilityIdentifier("audioSearch.empty")
            }
          }
        }
      }
    }
    .background(VA.bg.ignoresSafeArea())
    .preferredColorScheme(.dark)
    .onAppear { focused = true }
    .onDisappear { player.stop() }
  }
}

/// Chips that wrap onto as many lines as they need.
struct TrendingChips: View {
  let names: [String]
  let pick: (String) -> Void
  var body: some View {
    WrapLayout(spacing: 8) {
      ForEach(names, id: \.self) { n in
        Button { pick(n) } label: {
          Text(n).font(.subheadline).foregroundStyle(VA.text).padding(.horizontal, 12).padding(.vertical, 7).background(VA.card, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("audioSearch.chip.\(n)")
      }
    }
  }
}
