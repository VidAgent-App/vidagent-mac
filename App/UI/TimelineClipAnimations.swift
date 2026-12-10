// A photo or clip's Animations, In, Out and Combo: a sheet of tiles, None first, each showing its move on a little
// picture, a pick plays the clip once, and a slider for how long an In or Out takes. One undo step a pick or a drag;
// free. Combo is one animation over the clip's whole length (ClipAnimations.combos) in place of its In and Out: picking
// one clears them, picking an In or an Out clears it. The moves are ClipAnimations'. An In also lists the named presets
// (Rose puff, Tape frame, Curtains…: ClipAnimations.presets, video effects that open on the picture), each tile looping
// the effect's own preview: a main clip's and an overlay's.
// A magnifier and a bookmark before In and Out (TileSearch.swift): search by name or what people call it (the moves',
// presets' and combos' search words), and Favorites (a tile held down is kept there, on this device), each within the
// tab that's open.
import SwiftUI
import VideoAgentCore

struct ClipAnimationsPanel: View {
  let model: TimelineEditorModel
  enum Tab: String, CaseIterable { case enter = "In", exit = "Out", combo = "Combo" }
  @State private var tab = Tab.enter
  @State private var searching = false
  @State private var favoritesOnly = false
  @State private var query = ""
  @AppStorage("timelineAnimationFavorites") private var favoriteIDs = ""
  @AppStorage("timelineAnimationSearches") private var recentSearches = ""
  /// Suggested searches: words that find at least one of the tiles, at most twelve.
  static let trending: [String] = {
    let items = ClipAnimations.moves.map(\.searchItem) + ClipAnimations.presets.map(\.searchItem) + ClipAnimations.combos.map(\.searchItem)
    let words = ["fade", "zoom", "slide", "spin", "blur", "flash", "glitch", "shake", "pop", "flip", "swing", "drop", "rotate", "tape", "curtain"]
    return Array(words.filter { w in items.contains { LibrarySearch.matches(w, $0) } }.prefix(12))
  }()

  private var favorites: KeptList { KeptList(stored: favoriteIDs) }
  private var filtering: Bool { searching || favoritesOnly }
  /// The tiles that show: what's searched for (by name, category and search words, best first: LibrarySearch), what's in
  /// Favorites, or all of them.
  private func shown<T>(_ items: [T], _ id: (T) -> String, _ item: (T) -> LibrarySearch.Item) -> [T] {
    if searching { return LibrarySearch.ranked(items, query, item) }
    if favoritesOnly { return items.filter { favorites.contains(id($0)) } }
    return items
  }
  private var moves: [ClipAnimations.Move] { isCombo ? [] : shown(ClipAnimations.moves, \.id, \.searchItem) }
  private func keep(_ id: String) {
    var f = favorites
    let added = f.toggle(id)
    favoriteIDs = f.stored
    model.noteEffectFavorite(added)
  }
  private func remember() {
    var r = KeptList(stored: recentSearches)
    r.remember(query)
    recentSearches = r.stored
  }

  private var isOut: Bool { tab == .exit }
  private var isCombo: Bool { tab == .combo }
  private var current: EditDocument.ClipMotion? { isOut ? model.selectedMotion.exit : model.selectedMotion.enter }

  var body: some View {
    VStack(spacing: 6) {
      if searching {
        TileSearchField(query: $query, placeholder: "Search animations", id: "timeline.clipAnim",
                        submit: { remember() }, cancel: { searching = false; query = "" })
      }
      HStack(spacing: 18) {
        if !searching {
          Button { searching = true; favoritesOnly = false } label: { Image(systemName: "magnifyingglass").frame(minWidth: 28, minHeight: 32) }
            .buttonStyle(.plain).foregroundStyle(VA.text)
            .accessibilityLabel("Search animations")
            .accessibilityIdentifier("timeline.clipAnim.search")
          Button { favoritesOnly.toggle() } label: {
            Image(systemName: favoritesOnly ? "bookmark.fill" : "bookmark").frame(minWidth: 28, minHeight: 32)
          }
          .buttonStyle(.plain).foregroundStyle(favoritesOnly ? VA.gold : VA.text)
          .accessibilityLabel("Favorites")
          .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
          .accessibilityIdentifier("timeline.clipAnim.favorites")
        }
        ForEach(Tab.allCases, id: \.self) { k in
          Button { tab = k } label: {
            Text(k.rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(tab == k ? VA.text : VA.dim)
              .padding(.vertical, 8)
              .overlay(alignment: .bottom) { if tab == k { Capsule().fill(VA.gold).frame(width: 18, height: 2) } }
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(tab == k ? .isSelected : [])
          .accessibilityIdentifier("timeline.clipAnimTab.\(k.rawValue.lowercased())")
        }
        Spacer()
      }
      .padding(.horizontal, 16)
      ScrollView {
        if searching && LibrarySearch.isBlank(query) {
          TileSearchSuggestions(recent: KeptList(stored: recentSearches).ids, trending: Self.trending, id: "timeline.clipAnim",
                                pick: { query = $0; remember() }, clearRecent: { recentSearches = "" })
        } else {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
          if !filtering {
            let isNone = isCombo ? model.selectedCombo == nil : current == nil
            Button { if isCombo { model.setCombo(nil) } else { model.setMotion(out: isOut, kind: nil) } } label: {
              tile(on: isNone, name: "None") { Image(systemName: "circle.slash").font(.system(size: 20)).foregroundStyle(VA.dim) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("None")
            .accessibilityAddTraits(isNone ? .isSelected : [])
            .accessibilityIdentifier("timeline.clipAnim.none")
          }
          ForEach(moves) { m in
            let fav = favorites.contains(m.id)
            tile(on: current?.kind == m.id, name: m.name, kept: fav) { MovePreview(kind: m.id, out: isOut) }
              .pickOrKeep(name: m.name, on: current?.kind == m.id, kept: fav, id: "timeline.clipAnim." + m.id,
                          pick: { if searching { remember() }; model.setMotion(out: isOut, kind: m.id) }, keep: { keep(m.id) })
          }
        }
        .padding(.horizontal, 12)
        if isCombo {                                              // Combo: by kind (Zoom, Drift, Swing, Camera)
          ForEach(comboGroups, id: \.0) { group in
            if !filtering {
              Text(group.0).font(.caption.weight(.semibold)).foregroundStyle(VA.dim)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 10)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
              ForEach(group.1) { c in
                let fav = favorites.contains(c.id), on = model.selectedCombo == c.id
                tile(on: on, name: c.name, kept: fav) { ComboPreview(kind: c.id) }
                  .pickOrKeep(name: c.name, on: on, kept: fav, id: "timeline.clipAnim." + c.id,
                              pick: { if searching { remember() }; model.setCombo(c.id) }, keep: { keep(c.id) })
              }
            }
            .padding(.horizontal, 12)
          }
        }
        if tab == .enter {                                        // the presets: an In's, on a clip or an overlay
          ForEach(presetGroups, id: \.0) { group in
            if !filtering {
              Text(group.0).font(.caption.weight(.semibold)).foregroundStyle(VA.dim)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 10)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
              ForEach(group.1) { pre in
                let fav = favorites.contains(pre.id)
                tile(on: current?.kind == pre.id, name: pre.name, kept: fav) {
                  Image(systemName: "sparkles").foregroundStyle(VA.dim)
                }
                .pickOrKeep(name: pre.name, on: current?.kind == pre.id, kept: fav, id: "timeline.clipAnim." + pre.id,
                            pick: { if searching { remember() }; model.setMotion(out: false, kind: pre.id) }, keep: { keep(pre.id) })
              }
            }
            .padding(.horizontal, 12)
          }
        }
        if filtering && !anyShown {
          Text(searching ? "No animations found for “\(query.trimmingCharacters(in: .whitespaces))”"
                         : "No favorite animations yet. Press and hold an animation to add it to Favorites.")
            .font(.footnote).foregroundStyle(VA.dim).multilineTextAlignment(.center).padding(.horizontal, 24).padding(.top, 12)
            .accessibilityIdentifier("timeline.clipAnim.emptyNote")
        }
        }
      }
      if !isCombo, let m = current {
        let other = isOut ? model.selectedMotion.enter?.dur ?? 0 : model.selectedMotion.exit?.dur ?? 0
        let most = max(0.11, model.selectedPieceLength - other)
        HStack(spacing: 10) {
          Text(isOut ? "Out" : "In").font(.caption).foregroundStyle(VA.dim)
          Slider(value: Binding(get: { min(m.dur, most) }, set: { model.setMotionLength(out: isOut, $0, editing: true) }), in: 0.1...most) { editing in
            if !editing { model.setMotionLength(out: isOut, min(m.dur, most), editing: false) }
          }
          .tint(VA.gold)
          .accessibilityLabel("Length")
          .accessibilityIdentifier("timeline.clipAnimLength")
          Text(String(format: "%.1fs", m.dur)).font(.caption.monospacedDigit()).foregroundStyle(VA.text).frame(width: 40, alignment: .trailing)
        }
        .padding(.horizontal, 16)
      }
    }
    .padding(.top, 6)
    .onAppear { if model.selectedCombo != nil { tab = .combo } }   // (a clip with a Combo opens on its tab)
  }

  /// Whether a search or Favorites shows any tile in this tab.
  private var anyShown: Bool {
    isCombo ? !comboGroups.isEmpty : !moves.isEmpty || (tab == .enter && !presetGroups.isEmpty)
  }

  /// The Combos by kind, in order (only those a search or Favorites shows: then one group, as found, with no headings).
  private var comboGroups: [(String, [ClipAnimations.Combo])] {
    // (the Basic ones draw the picture's mirror image, copies and blur round a main clip or photo; an overlay is drawn by
    // its own view, which moves it only, so it's offered the others)
    let offered = model.selectedClipOverlay == nil ? ClipAnimations.combos : ClipAnimations.combos.filter { !ClipAnimations.isBasic($0.id) }
    let list = shown(offered, \.id, \.searchItem)
    if filtering { return list.isEmpty ? [] : [("", list)] }
    return list.reduce(into: [(String, [ClipAnimations.Combo])]()) { groups, c in
      if let i = groups.firstIndex(where: { $0.0 == c.category }) { groups[i].1.append(c) } else { groups.append((c.category, [c])) }
    }
  }

  /// The presets by Video effects' kind of them (Openings, Reveals), in order (only those a search or Favorites shows:
  /// then one group, as found, with no headings).
  private var presetGroups: [(String, [ClipAnimations.Preset])] {
    let list = shown(ClipAnimations.presets, \.id, \.searchItem)
    if filtering { return list.isEmpty ? [] : [("", list)] }
    return list.reduce(into: [(String, [ClipAnimations.Preset])]()) { groups, pre in
      if let i = groups.firstIndex(where: { $0.0 == pre.category }) { groups[i].1.append(pre) } else { groups.append((pre.category, [pre])) }
    }
  }

  private func tile<V: View>(on: Bool, name: String, kept: Bool = false, @ViewBuilder _ content: () -> V) -> some View {
    VStack(spacing: 4) {
      ZStack { RoundedRectangle(cornerRadius: 6).fill(VA.card); content() }
        .frame(height: 58)
        .clipped()
        .overlay(alignment: .topTrailing) { if kept { FavoriteMark() } }
        .overlay { RoundedRectangle(cornerRadius: 6).stroke(on ? VA.gold : .clear, lineWidth: 2) }
      Text(name).font(.caption2).foregroundStyle(on ? VA.gold : VA.dim).lineLimit(1).minimumScaleFactor(0.8)
    }
  }
}

/// A little picture doing a move, over and over.
private struct MovePreview: View {
  let kind: String
  let out: Bool

  var body: some View {
    TimelineView(.animation) { context in
      let period = 1.4, phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
      let p = out ? max(0, 1 - phase * 1.4) : min(1, phase * 1.4)
      let s = ClipAnimations.state(kind, p, out: out)
      RoundedRectangle(cornerRadius: 3).fill(VA.gold)
        .frame(width: 26, height: 40)
        .scaleEffect(x: s.scale * s.flipX, y: s.scale)
        .rotationEffect(.degrees(s.rotate))
        .offset(x: s.dx * 26, y: s.dy * 26)
        .opacity(s.opacity)
    }
    .accessibilityHidden(true)
  }
}

/// A little picture with a Combo on it, over and over: a scene filling the tile, moved as a clip three seconds long is
/// (ClipAnimations.combo, what the preview and the saved video draw), the tile's edge cropping it as the frame does. A
/// Basic one's mirrored or repeated edges and layers are drawn round it too, its blur softly.
/// A card's round corners (Rotate Out), and nothing at all otherwise.
private struct CardCorners: ViewModifier {
  let radius: Double
  func body(content: Content) -> some View {
    if radius > 0 { content.clipShape(RoundedRectangle(cornerRadius: radius)) } else { content }
  }
}

private struct EffectSketch: View {
  let effect: String, fx: [Double]
  var body: some View { EmptyView() }
}

private struct ComboPreview: View {
  let kind: String
  static let length = 3.0

  var body: some View {
    TimelineView(.animation) { context in
      let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.length)
      let s = ClipAnimations.combo(kind, at: t, length: Self.length) ?? .init()
      GeometryReader { g in
        let w = g.size.width, h = g.size.height, mirror = s.edges == .mirror, reach = s.edges == .none ? 0 : 1
        ZStack {
          if s.layers {
            ForEach((1...8).reversed(), id: \.self) { i in scene(g.size).scaleEffect(pow(1.25, Double(i))) }
          }
          ForEach(-reach...reach, id: \.self) { i in
            ForEach(-reach...reach, id: \.self) { j in
              scene(g.size)
                .scaleEffect(x: mirror && i % 2 != 0 ? -1 : 1, y: mirror && j % 2 != 0 ? -1 : 1)
                .offset(x: CGFloat(i) * w, y: CGFloat(j) * h)
            }
          }
        }
        .overlay { if let e = s.effect { EffectSketch(effect: e, fx: s.fx) } }
        .modifier(CardCorners(radius: s.corner * w))      // (only a card's: a clip would cut off the edges and layers)
        .scaleEffect(s.scale)
        .rotationEffect(.degrees(s.rotate))
        .offset(x: s.dx * w, y: s.dy * h)
        // Super Zoom's 3D swing, roughly: how far it's turned, read from how much nearer its left side is than its right
        .rotation3DEffect(.degrees(Self.swing(s.warp)), axis: (x: 0, y: 1, z: 0), perspective: 0.8)
        .blur(radius: min(4, 0.3 * (hypot(s.blurX * w, s.blurY * h) + s.zoomBlur * w + s.spin) + s.soft * w))   // (soft is a radius already)
      }
    }
    .accessibilityHidden(true)
  }

  /// About how many degrees a Super Zoom homography has the picture swung about its middle (0 flat), for the tile.
  static func swing(_ h: [Double]?) -> Double {
    guard let h, h.count == 9 else { return 0 }
    let mid = 0.5 * h[6] + 0.5 * h[7] + h[8]
    guard abs(mid) > 1e-6 else { return 0 }
    return atan(0.5 * h[6] / mid) * 180 / .pi
  }

  private func scene(_ size: CGSize) -> some View {
    ZStack(alignment: .bottom) {
      LinearGradient(colors: [Color(red: 0.36, green: 0.55, blue: 0.85), Color(red: 0.85, green: 0.72, blue: 0.5)], startPoint: .top, endPoint: .bottom)
      Circle().fill(VA.gold).frame(width: size.height * 0.32).offset(x: size.width * 0.18, y: -size.height * 0.5)
      Ellipse().fill(Color(red: 0.25, green: 0.42, blue: 0.3)).frame(width: size.width * 1.3, height: size.height * 0.5).offset(y: size.height * 0.2)
    }
    .frame(width: size.width, height: size.height)
    .clipped()
  }
}

/// A clip's In and Out in its VoiceOver words.
enum ClipAnimationMarks {
  /// ", In animation 0.5 seconds, Out animation 0.7 seconds".
  static func label(_ m: (enter: Double, exit: Double)) -> String {
    (m.enter > 0 ? ", In animation \(String(format: "%.1f", m.enter)) seconds" : "") + (m.exit > 0 ? ", Out animation \(String(format: "%.1f", m.exit)) seconds" : "")
  }
}
