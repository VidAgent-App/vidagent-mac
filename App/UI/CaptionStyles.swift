// The word-caption looks. Here: their names and a small SwiftUI likeness for the Settings picker. The fonts ship in
// the app for the graphics renderer and are registered at launch so these previews can use them too.
import SwiftUI
import CoreText

struct CaptionStyle: Identifiable {
  let id: String, name: String
  var font: String                       // PostScript name or system family
  var size: CGFloat = 26
  var upper = false
  var base: Color = .white, now: Color = .yellow
  var outline: Color? = .black
  var glow: Color? = nil
  var bg: Color? = nil, nowBg: Color? = nil
  var italic = false
  var group = "Classic"

  @MainActor static var all: [CaptionStyle] { CaptionCatalog.shared.styles }
  static let builtIn: [CaptionStyle] = [
    .init(id: "hype", name: "Hype", font: "Bangers-Regular", size: 30, upper: true, base: .white, now: Color(red: 1, green: 1, blue: 0)),
    .init(id: "explosive", name: "Explosive", font: "ArchivoBlack-Regular", base: Color(red: 1, green: 0.87, blue: 0), now: .white, outline: nil, glow: .orange),
    .init(id: "vibrant", name: "Vibrant", font: "ArchivoBlack-Regular", base: .white, now: .white, glow: .pink),
    .init(id: "word-focus", name: "Word focus", font: "ArchivoBlack-Regular", size: 22, upper: true, now: .white, nowBg: Color(red: 0.97, green: 0.44, blue: 0)),
    .init(id: "classic", name: "Classic", font: "Arial-BoldMT", size: 20, now: .white),
    .init(id: "default", name: "Bold", font: "ArchivoBlack-Regular", size: 22, now: .white),
    .init(id: "fast", name: "Fast", font: "SnellRoundhand-Bold", size: 30, now: .white),
    .init(id: "line-focus", name: "Line focus", font: "ArchivoBlack-Regular", size: 22, upper: true, now: .white, bg: Color(red: 0.08, green: 0.16, blue: 0.94), nowBg: Color(red: 0.08, green: 0.16, blue: 0.94)),
    .init(id: "minimalist", name: "Minimal", font: "HelveticaNeue", size: 18, base: .white.opacity(0.7), now: .white, outline: nil, bg: .black.opacity(0.6), nowBg: .black.opacity(0.6)),
    .init(id: "neo-minimal", name: "Code", font: "Menlo-Regular", size: 17, base: Color(white: 0.5), now: Color(red: 0.34, green: 0.61, blue: 0.84), outline: nil, bg: Color(white: 0.12), nowBg: Color(white: 0.15)),
    .init(id: "retro-gaming", name: "Retro game", font: "PressStart2P-Regular", size: 13, base: .white, now: Color(red: 1, green: 1, blue: 0.53), outline: nil, bg: Color(red: 0.08, green: 0.08, blue: 0.31), nowBg: Color(red: 0.08, green: 0.08, blue: 0.31)),
  ]
  @MainActor static func named(_ id: String) -> CaptionStyle { all.first { $0.id == id } ?? builtIn[0] }

  /// Makes the bundled caption fonts available to SwiftUI (once, at launch).
  static func registerFonts() {
    for url in Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [] {
      CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
  }

  init(id: String, name: String, font: String, size: CGFloat = 26, upper: Bool = false, base: Color = .white, now: Color = .yellow,
       outline: Color? = .black, glow: Color? = nil, bg: Color? = nil, nowBg: Color? = nil, italic: Bool = false) {
    self.id = id; self.name = name; self.font = font; self.size = size; self.upper = upper; self.base = base; self.now = now
    self.outline = outline; self.glow = glow; self.bg = bg; self.nowBg = nowBg; self.italic = italic
  }
}

/// The caption styles built into the app, with the person's favorites and recent picks (kept on this device).
@MainActor @Observable
final class CaptionCatalog {
  static let shared = CaptionCatalog()
  let styles = CaptionStyle.builtIn
  /// Saved favorite style IDs (newest first), persisted locally across sessions.
  private(set) var favorites: [String] = []
  /// Recently picked style IDs (most recent first, capped at 20), persisted locally across sessions.
  private(set) var recents: [String] = []
  private static let favoritesKey = "captionStyleFavorites"
  private static let recentsKey = "captionStyleRecents"

  init() {
    favorites = UserDefaults.standard.stringArray(forKey: Self.favoritesKey) ?? []
    recents = UserDefaults.standard.stringArray(forKey: Self.recentsKey) ?? []
  }

  func isFavorite(_ id: String) -> Bool { favorites.contains(id) }

  func toggleFavorite(_ id: String) {
    if let idx = favorites.firstIndex(of: id) {
      favorites.remove(at: idx)
    } else {
      favorites.insert(id, at: 0)
    }
    UserDefaults.standard.set(favorites, forKey: Self.favoritesKey)
  }

  func recordRecent(_ id: String) {
    guard !id.isEmpty, id != "none" else { return }
    var next = recents.filter { $0 != id }
    next.insert(id, at: 0)
    if next.count > 20 { next = Array(next.prefix(20)) }
    recents = next
    UserDefaults.standard.set(recents, forKey: Self.recentsKey)
  }

  /// The filter row: All, Favorites, Recents (when any), then the groups.
  var filters: [String] { ["All", "Favorites"] + (recents.isEmpty ? [] : ["Recents"]) + groups.map(\.0) }
  /// Search styles in a section by name, group and font.
  func search(_ query: String, section: String) -> [CaptionStyle] {
    var seen = Set<String>()
    return groups(for: section).flatMap(\.1).filter { s in
      seen.insert(s.id).inserted && ExploreSearch.matches(query, [s.name, s.group, s.font])
    }
  }

  /// The styles for a filter, still grouped.
  func groups(for filter: String) -> [(String, [CaptionStyle])] {
    if filter == "All" { return groups }
    if filter == "Favorites" {
      let favs = favorites.compactMap { id in styles.first { $0.id == id } }
      return [("Favorites", favs)]
    }
    if filter == "Recents" {
      let recs = recents.compactMap { id in styles.first { $0.id == id } }
      return [("Recents", recs)]
    }
    return groups.filter { $0.0 == filter }
  }

  var groups: [(String, [CaptionStyle])] {
    var order: [String] = [], by: [String: [CaptionStyle]] = [:]
    for s in styles { if by[s.group] == nil { order.append(s.group) }; by[s.group, default: []].append(s) }
    return order.map { ($0, by[$0] ?? []) }
  }
}

/// The person's changes to a caption style, kept with the video's Captions setting; anything left unset is the
/// style's own.
struct CaptionLook: Codable, Equatable {
  var size: Double?                       // px on a 1080-wide frame
  var pos: Double?                        // the line's middle as a share of the height; nil: clear of the face on its own
  var fontFamily: String?
  var fontWeight: Int?
  var italic: Bool?
  var colors: [String: String]?           // textColor, activeColor, backgroundColor, outlineColor: "#RRGGBB" or "rgba(…)"
  // how captions are cut, shown and move (the renderer's names; each nil keeps the style's own)
  var words: Int?                         // the most words in a caption
  var textCase: String?                   // normal, upper, lower
  var x: Double?                          // the caption's middle across the frame, a share of the width
  var lineBreak: Bool?, punctuation: Bool?, silences: Bool?
  var stroke: String?                     // none, thin, medium, large (its colour is colors.outlineColor)
  var strokeWidth: Double?                // continuous outline width 0…24 (0 turns outline off)
  var shadow: String?, shadowColor: String?   // none, small, medium, large
  var shadowBlur: Double?, shadowDistance: Double?, shadowAngle: Double?, shadowOpacity: Double?
  var align: String?                      // left, center, right
  var letterSpacing: Double?, lineHeight: Double?
  var backgroundOpacity: Double?, backgroundRadius: Double?, backgroundPadX: Double?, backgroundPadY: Double?, backgroundBlur: Bool?
  var glowColor: String?, glowBlur: Double?, glowScope: String?
  var textGradient: [String]?, textGradientAngle: Double?
  var underline: Bool?, hollow: Bool?, extrude: Bool?, extrudeColor: String?
  var highlightMode: String?
  var customFontFile: String?
  var emoji: Bool?, emojiPosition: String?, emojiAnimation: String?   // word or top; none, pop, spin, bounce
  var keywords: Bool?, keywordColors: [String]?, keywordBackground: String?, keywordShadow: Bool?, keywordAnimation: String?
  var captionAnimation: String?, wordAnimation: String?, animationVariants: Bool?

  var isEmpty: Bool { payload.isEmpty }

  /// As it's saved: {size, pos, appearance: {colours…, fontFamily, fontWeight, italic, words, case, x…}}.
  var payload: [String: Any] {
    var o: [String: Any] = [:], a: [String: Any] = colors ?? [:]
    if let size { o["size"] = size }
    if let pos { o["pos"] = pos }
    let fields: [(String, Any?)] = [("fontFamily", fontFamily), ("fontWeight", fontWeight), ("italic", italic), ("customFontFile", customFontFile), ("words", words), ("case", textCase), ("x", x),
      ("align", align), ("letterSpacing", letterSpacing), ("lineHeight", lineHeight),
      ("lineBreak", lineBreak), ("punctuation", punctuation), ("silences", silences),
      ("stroke", stroke), ("strokeWidth", strokeWidth),
      ("shadow", shadow), ("shadowColor", shadowColor), ("shadowBlur", shadowBlur), ("shadowDistance", shadowDistance), ("shadowAngle", shadowAngle), ("shadowOpacity", shadowOpacity),
      ("backgroundOpacity", backgroundOpacity), ("backgroundRadius", backgroundRadius), ("backgroundPadX", backgroundPadX), ("backgroundPadY", backgroundPadY), ("backgroundBlur", backgroundBlur),
      ("glowColor", glowColor), ("glowBlur", glowBlur), ("glowScope", glowScope),
      ("textGradient", textGradient), ("textGradientAngle", textGradientAngle),
      ("underline", underline), ("hollow", hollow), ("extrude", extrude), ("extrudeColor", extrudeColor),
      ("highlightMode", highlightMode),
      ("emoji", emoji), ("emojiPosition", emojiPosition), ("emojiAnimation", emojiAnimation), ("keywords", keywords), ("keywordColors", keywordColors),
      ("keywordBackground", keywordBackground), ("keywordShadow", keywordShadow), ("keywordAnimation", keywordAnimation),
      ("captionAnimation", captionAnimation), ("wordAnimation", wordAnimation), ("animationVariants", animationVariants)]
    for case let (k, v?) in fields { a[k] = v }
    if !a.isEmpty { o["appearance"] = a }
    return o
  }

  init() {}
}

extension Color {
  /// "#RRGGBB" when it's solid, else "rgba(r,g,b,a)": how the renderer takes a colour.
  var css: String {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    UIColor(self).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).getRed(&r, green: &g, blue: &b, alpha: &a)
    let n = [r, g, b].map { Int((min(1, max(0, $0)) * 255).rounded()) }
    if a >= 0.995 { return String(format: "#%02X%02X%02X", n[0], n[1], n[2]) }
    return "rgba(\(n[0]),\(n[1]),\(n[2]),\((Double(a) * 100).rounded() / 100))"
  }

  /// "#rrggbb", for a color field's value (Color(css:) reads it back).
  var hex: String {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
    // UIColor may return 88.999999 for a stored channel of 89. Truncating darkens a saved color every time it opens.
    func byte(_ component: CGFloat) -> Int { Int((max(0, min(1, component)) * 255).rounded()) }
    return String(format: "#%02x%02x%02x", byte(r), byte(g), byte(b))
  }

  /// "#RRGGBB", "#RGB" or "rgba(r,g,b,a)" from a style's data.
  init?(css: String?) {
    guard var s = css?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
    if s.hasPrefix("rgb") {
      let n = s.drop { $0 != "(" }.dropFirst().prefix { $0 != ")" }.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
      guard n.count >= 3 else { return nil }
      self = Color(red: n[0] / 255, green: n[1] / 255, blue: n[2] / 255).opacity(n.count > 3 ? n[3] : 1); return
    }
    s = s.replacingOccurrences(of: "#", with: "")
    if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
    guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
    self = Color(red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
  }
}

/// "THIS CHANGES": one word as it's said, one already said, in the style's look.
struct CaptionSample: View {
  let style: CaptionStyle
  var body: some View {
    CaptionWords(style: style)
    .padding(.horizontal, 10).frame(height: 64).frame(maxWidth: .infinity)
    .background(LinearGradient(colors: [Color(white: 0.32), Color(white: 0.16)], startPoint: .top, endPoint: .bottom), in: RoundedRectangle(cornerRadius: 12))
  }
}

/// The two sample words alone (to lay over a frame of footage).
struct CaptionWords: View {
  let style: CaptionStyle
  var scale: CGFloat = 1
  var body: some View {
    HStack(spacing: 4 * scale) {
      word("This", now: false)
      word("changes", now: true)
    }
  }
  private func word(_ w: String, now: Bool) -> some View {
    let t = Text(style.upper ? w.uppercased() : w).font(.custom(style.font, size: style.size * scale).weight(.regular))
      .italic(style.italic).foregroundStyle(now ? style.now : style.base)
    return t
      .padding(.horizontal, (style.bg ?? style.nowBg) == nil ? 0 : 5).padding(.vertical, (style.bg ?? style.nowBg) == nil ? 0 : 2)
      .background((now ? style.nowBg : style.bg) ?? .clear, in: RoundedRectangle(cornerRadius: 4))
      .shadow(color: style.outline ?? .clear, radius: 0, x: 1.5, y: 1.5)
      .shadow(color: style.outline ?? .clear, radius: 0, x: -1.5, y: -1.5)
      .shadow(color: (style.glow ?? .clear).opacity(now ? 1 : 0.6), radius: now ? 6 : 3)
      .lineLimit(1).minimumScaleFactor(0.5)
  }
}

struct CaptionFilterBar: View {
  @Binding var selection: String
  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(CaptionCatalog.shared.filters, id: \.self) { f in
          Button { withAnimation(.snappy) { selection = f } } label: {
            Text(f).font(.footnote.weight(.semibold)).foregroundStyle(selection == f ? .black : VA.text)
              .padding(.horizontal, 14).padding(.vertical, 8)
              .background(selection == f ? VA.gold : VA.card, in: Capsule())
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 16)
    }
  }
}
