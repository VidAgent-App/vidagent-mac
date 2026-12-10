// Explore's search and filters, for caption styles and graphics. Everything is already on the Mac (a few hundred
// items), so search runs here: every word typed has to match something about the item (its name, section, look,
// font…), allowing a typo in longer words and a few everyday synonyms.
import SwiftUI

enum ExploreSearch {
  /// Words people use for things the catalog names differently.
  private static let synonyms: [String: [String]] = [
    "chart": ["data", "graph", "pie", "line chart", "bar chart"], "graph": ["data", "chart"], "stats": ["data", "number", "stat"],
    "insta": ["social", "profile", "story"], "instagram": ["social", "profile", "story"], "tiktok": ["social", "viral"],
    "youtube": ["subscribe", "channel", "social"], "music": ["player", "vinyl", "audio", "now playing"],
    "money": ["cash", "price", "bank", "finance", "spend"], "logo": ["logos", "brand"], "text": ["type", "word", "title"],
    "notification": ["notifications", "banner", "alert"], "chat": ["message", "messages", "bubble"],
    "neon": ["glow"], "highlight": ["boxes", "karaoke"], "bold": ["heavy", "black"], "handwriting": ["handwritten", "script"],
    "minimal": ["plain", "simple", "minimal"], "retro": ["pixel", "8-bit", "vintage"],
  ]

  /// Does every word of the query match the item's words?
  static func matches(_ query: String, _ haystack: [String]) -> Bool {
    let words = haystack.joined(separator: " ").lowercased()
    let tokens = words.split { !$0.isLetter && !$0.isNumber }.map(String.init)
    for q in query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init) where !q.isEmpty {
      // what was typed: the start of a word, or one typo off; a synonym: a whole word (so "line" isn't "headline")
      let hit = tokens.contains { $0.hasPrefix(q) || (q.count >= 5 && $0.count >= 4 && close($0, q)) }
        || (synonyms[q] ?? []).contains { syn in syn.contains(" ") ? words.contains(syn) : tokens.contains(syn) }
      if !hit { return false }
    }
    return true
  }

  /// One typo apart: the word, or its start as long as what was typed.
  private static func close(_ word: String, _ q: String) -> Bool {
    let s = Array(q)
    return edits(Array(word.prefix(s.count)), s) <= 1 || edits(Array(word), s) <= 1
  }
  private static func edits(_ a: [Character], _ b: [Character]) -> Int {
    if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
    var prev = Array(0...b.count)
    for i in 1...a.count {
      var cur = [i] + Array(repeating: 0, count: b.count)
      for j in 1...b.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)) }
      prev = cur
    }
    return prev[b.count]
  }
}

/// The search box at the top of an Explore section.
struct ExploreSearchField: View {
  @Binding var text: String
  let prompt: String
  @FocusState private var focused: Bool
  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass").foregroundStyle(VA.dim)
      TextField("", text: $text, prompt: Text(prompt).foregroundStyle(VA.dim))
        .foregroundStyle(VA.text).focused($focused)
        .accessibilityLabel(prompt)
        .autocorrectionDisabled().textInputAutocapitalization(.never)
      if !text.isEmpty {
        Button { text = ""; focused = false } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(VA.dim) }
          .buttonStyle(.plain).accessibilityLabel("Clear search")
      }
    }
    .padding(.horizontal, 14).padding(.vertical, 9)
    .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 8))
    .overlay {
      RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.07), lineWidth: 1)
    }
  }
}

/// A row of chips. One choice (sections) or several (looks, which narrow together).
struct ExploreChips: View {
  let options: [String]
  let selected: Set<String>
  var style = Style.primary
  let tap: (String) -> Void
  enum Style { case primary, secondary }

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 6) {
        ForEach(options, id: \.self) { o in
          let on = selected.contains(o)
          Button { withAnimation(.snappy) { tap(o) } } label: {
            HStack(spacing: 5) {
              if style == .secondary, let c = Self.swatch[o] { Circle().fill(c).frame(width: 9, height: 9) }
              Text(o)
            }
            .font(style == .primary ? .footnote.weight(.semibold) : .caption.weight(.semibold))
            .foregroundStyle(on ? (style == .primary ? .black : VA.onText) : VA.text)
            .padding(.horizontal, style == .primary ? 14 : 11).padding(.vertical, style == .primary ? 8 : 6)
            .background(on ? (style == .primary ? VA.gold : VA.text) : VA.card, in: Capsule())
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 16)
    }
  }
  /// The color filters get a dot of their color.
  static let swatch: [String: Color] = [
    "Yellow": Color(red: 1, green: 0.85, blue: 0.1), "Red": Color(red: 0.95, green: 0.25, blue: 0.25), "Pink": Color(red: 1, green: 0.35, blue: 0.75),
    "Blue": Color(red: 0.3, green: 0.55, blue: 1), "Green": Color(red: 0.25, green: 0.85, blue: 0.4),
  ]
}

/// "12 styles" and, when something narrows the list, a way back to everything.
struct ExploreResultsHeader: View {
  let count: Int
  let noun: String
  let clear: () -> Void
  var body: some View {
    HStack {
      Text("\(count) \(noun)\(count == 1 ? "" : "s")").font(.headline).foregroundStyle(VA.text)
      Spacer()
      Button("Clear filters", action: clear).font(.footnote.weight(.semibold)).foregroundStyle(VA.accent)
    }
    .padding(.top, 4)
  }
}

/// Nothing matched.
struct ExploreNoResults: View {
  let what: String
  var body: some View {
    VStack(spacing: 8) {
      Image(systemName: "magnifyingglass").font(.system(size: 28)).foregroundStyle(VA.dim)
      Text("No \(what) match").font(.headline).foregroundStyle(VA.text)
      Text("Try another word, or clear the filters.").font(.subheadline).foregroundStyle(VA.dim)
    }
    .frame(maxWidth: .infinity).padding(.vertical, 40)
  }
}
