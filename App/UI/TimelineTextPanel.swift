// Text's panel: Add text and a text's Style open the same panel over the timeline, a field with ✓ over one sideways row
// of tabs and the open tab. A new text lands boxed on the preview at once with no keyboard, as a draft beside the
// timeline. What's typed redraws on the video with each key, and Return adds a line; the panel rides up with the
// keyboard, the tabs still showing and ✓ swapped for a button that puts the keyboard away. ✓ keeps a new text as one
// undo step; closing it empty leaves nothing.
import SwiftUI
import VideoAgentCore

struct TextPanel: View {
  let model: TimelineEditorModel
  @Binding var tab: Tab
  /// The field has the keyboard (the editor makes the panel its height).
  @Binding var typing: Bool
  /// The eyedropper: gives the colour picked from the picture to its closure.
  var eyedrop: (@escaping (String) -> Void) -> Void = { _ in }
  /// The panel's height: tall, or low so the whole preview shows (the handle's, and a pick's first).
  @Binding var low: Bool
  /// A template or the like was picked: the panel drops and it plays.
  var picked: () -> Void = {}
  let done: () -> Void
  enum Tab: String, CaseIterable { case templates = "Templates", fonts = "Fonts", styles = "Styles", effects = "Effects", bubbles = "Bubbles", animations = "Animations", presets = "Presets" }
  @FocusState private var focused: Bool
  /// What's selected in the field.
  @State private var selection: TextSelection?
  /// The selected characters of the field's words, when some are.
  private var chosenWords: Range<Int>? {
    guard let selection, case .selection(let r) = selection.indices, !r.isEmpty, let words = model.textWords,
          r.lowerBound >= words.startIndex, r.upperBound <= words.endIndex else { return nil }
    let a = words.distance(from: words.startIndex, to: r.lowerBound), b = words.distance(from: words.startIndex, to: r.upperBound)
    return a < b ? a..<b : nil
  }
  /// Edit: the keyboard up with the caret after the last letter. The field keeps a selection (for styling some words), so
  /// focusing it alone would leave the caret after the first letter, and typing would go into the word.
  private func typeAtTheEnd() {
    selection = TextSelection(insertionPoint: (model.textWords ?? "").endIndex)
    focused = true
    model.wantsTextKeyboard = false
  }
  /// The ⤢ page is open, with the script it started from; what Apply gave, used once the page has gone.
  @State private var scripting = false
  @State private var script = ""
  @State private var applied: String?

  private var visibleTabs: [Tab] {
    return Tab.allCases
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        HStack(spacing: 0) {
          TextField("Enter text", text: Binding(get: { model.textWords ?? "" }, set: { model.typeText($0) }), selection: $selection, axis: .vertical)
            .lineLimit(1...3)
            .focused($focused)
            .font(.body).foregroundStyle(VA.text)
            .padding(.leading, 12).padding(.vertical, 9)
            .accessibilityIdentifier("timeline.textField")
          // ⤢: the whole script on its own page, a text a line
          Button { script = model.textWords ?? ""; focused = false; scripting = true } label: {
            Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(VA.text)
              .frame(width: 40, height: 38)
          }
          .accessibilityLabel("Paste a script")
          .accessibilityIdentifier("timeline.textScript")
        }
        .background(VA.bg, in: RoundedRectangle(cornerRadius: 10))
        // Edit style on the selection: Styles opens on those words alone
        if focused, let chosen = chosenWords {
          Button {
            model.styleSelectedWords(from: chosen.lowerBound, to: chosen.upperBound)
            focused = false
            tab = .styles
          } label: {
            Text("Edit style").font(.footnote.weight(.semibold)).foregroundStyle(.black)
              .padding(.horizontal, 10).padding(.vertical, 7).background(VA.gold, in: Capsule())
          }
          .accessibilityIdentifier("timeline.textEditStyle")
        }
        if focused {
          Button { focused = false } label: {
            Image(systemName: "keyboard.chevron.compact.down").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
          }
          .accessibilityLabel("Done typing")
          .accessibilityIdentifier("timeline.textKeyboardDone")
        } else {
          Button(action: done) {
            Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
          }
          .accessibilityLabel("Done")
          .accessibilityIdentifier("timeline.textDone")
        }
      }
      .padding(.leading, 12).padding(.trailing, 4).padding(.top, 6)
      if !focused {
        // the grab handle: a tap or a drag changes the panel's height
        Capsule().fill(VA.dim.opacity(0.6)).frame(width: 36, height: 4)
          .padding(.vertical, 6).padding(.horizontal, 30).contentShape(Rectangle())
          .onTapGesture { low.toggle() }
          .gesture(DragGesture(minimumDistance: 6).onEnded { v in
            if v.translation.height > 20 { low = true } else if v.translation.height < -20 { low = false }
          })
          .accessibilityElement()
          .accessibilityLabel(low ? "Make the panel taller" : "Make the panel shorter")
          .accessibilityAddTraits(.isButton)
          .accessibilityAction { low.toggle() }
          .accessibilityIdentifier("timeline.textPanelHandle")
      }
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 18) {
          ForEach(visibleTabs, id: \.self) { k in
            Button { tab = k; focused = false } label: {     // a tab shows its page: the keyboard goes
              Text(k.rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(tab == k ? VA.text : VA.dim)
                .padding(.vertical, 8)
                .overlay(alignment: .bottom) { if tab == k { Capsule().fill(VA.gold).frame(width: 18, height: 2) } }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(tab == k ? .isSelected : [])
            .accessibilityIdentifier("timeline.textTab.\(k.rawValue.lowercased())")
          }
        }
        .padding(.horizontal, 16)
      }
      Rectangle().fill(VA.line).frame(height: 1)
      if !focused {
        switch tab {
        case .templates: TextTemplateGrid(model: model, picked: picked)
        case .fonts: TextFontGrid(model: model, current: model.wordRange.flatMap { w in model.panelText.flatMap { model.cut.wordStyleOf($0, w)?.font } }
                                  ?? model.panelText?.font ?? Graphics.textFonts[0].name)
        case .styles: TextStylesPage(model: model, eyedrop: eyedrop)
        case .effects: TextEffectsGrid(model: model, picked: picked)
        case .bubbles: TextBubbleGrid(model: model, picked: picked)
        case .animations: TextAnimationsPage(model: model, picked: picked)
        case .presets: TextPresetsGrid(model: model, picked: picked)
        }
        Spacer(minLength: 0)
      }
    }
    .background(VA.card)
    .onChange(of: focused) { _, f in typing = f; if !f { model.endTyping() } }
    .onChange(of: model.wantsTextKeyboard) { _, w in if w { typeAtTheEnd() } }
    .onAppear { if model.wantsTextKeyboard { DispatchQueue.main.async { typeAtTheEnd() } } }
    .onDisappear { typing = false }
    .fullScreenCover(isPresented: $scripting, onDismiss: {
      guard let s = applied else { return }
      applied = nil
      if model.applyScript(s) { done() }                 // a text a line: the panel closes on the first
    }) {
      ScriptEditor(script: Binding(get: { script }, set: { script = $0; applied = $0 }),
                   hint: "Paste your text here, and insert line breaks to split it into separate texts.", ids: "timeline.script") {
        scripting = false
      }
    }
  }
}

/// The panel's Templates tab: ready-made looks four across, Default first and outlined; a tap makes it this text's look
/// (and a text with no words takes the template's words), one undo step, and the text plays. A magnifier searches them by
/// name and words, and a press and hold keeps one in Favorites on this device.
struct TextTemplateGrid: View {
  let model: TimelineEditorModel
  let picked: () -> Void
  @State private var searching = false
  @State private var query = ""
  @State private var favoritesOnly = false
  @AppStorage("timelineTextTemplateFavorites") private var favoriteIDs = ""
  private var favorites: [String] { favoriteIDs.split(separator: "\n").map(String.init) }
  private func toggleFavorite(_ id: String) {
    var f = favorites
    if let i = f.firstIndex(of: id) { f.remove(at: i) } else { f.append(id) }
    favoriteIDs = f.joined(separator: "\n")
  }

  /// What's searched: a template's name, its words and its id, since the tiles show no names.
  private var shown: [CoverTemplate] {
    if searching {
      let q = query.trimmingCharacters(in: .whitespaces)
      return q.isEmpty ? [] : CoverTemplate.all.filter { [$0.name, $0.words ?? "", $0.id].joined(separator: " ").localizedCaseInsensitiveContains(q) }
    }
    return favoritesOnly ? CoverTemplate.all.filter { favorites.contains($0.id) } : CoverTemplate.all
  }

  var body: some View {
    VStack(spacing: 6) {
      if searching {
        HStack(spacing: 10) {
          HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(VA.dim)
            TextField("Search templates", text: $query).font(.footnote).foregroundStyle(VA.text)
              .textInputAutocapitalization(.never).autocorrectionDisabled()
              .accessibilityIdentifier("timeline.textTemplateSearch")
          }
          .padding(.horizontal, 10).frame(minHeight: 32).background(VA.bg, in: Capsule())
          Button("Cancel") { searching = false; query = "" }.font(.footnote).foregroundStyle(VA.text)
            .accessibilityIdentifier("timeline.textTemplateSearchCancel")
        }
        .padding(.horizontal, 12)
      } else {
        HStack(spacing: 14) {
          Button { searching = true } label: { Image(systemName: "magnifyingglass").frame(minWidth: 26, minHeight: 32) }
            .buttonStyle(.plain).foregroundStyle(VA.text)
            .accessibilityLabel("Search templates")
            .accessibilityIdentifier("timeline.textTemplateSearchOpen")
          Button { favoritesOnly.toggle() } label: {
            Image(systemName: favoritesOnly ? "bookmark.fill" : "bookmark").frame(minWidth: 26, minHeight: 32)
          }
          .buttonStyle(.plain).foregroundStyle(favoritesOnly ? VA.gold : VA.text)
          .accessibilityLabel("Favorites")
          .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
          .accessibilityIdentifier("timeline.textTemplateFavorites")
          Spacer()
        }
        .padding(.horizontal, 12)
      }
      ScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
          ForEach(shown) { t in
            let on = (model.panelText?.template ?? "default") == t.id
            Button { model.pickTemplate(t); picked() } label: {
              ZStack {
                RoundedRectangle(cornerRadius: 8).fill(VA.bg)
                if let img = t.picture { Image(uiImage: img).resizable().scaledToFit().padding(6) }
              }
              .frame(height: 64)
              .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? VA.text : .clear, lineWidth: 1.5))
            }
            .buttonStyle(.plain)
            .contextMenu { Button(favorites.contains(t.id) ? "Remove from Favorites" : "Add to Favorites") { toggleFavorite(t.id) } }
            .accessibilityLabel(t.name)
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityIdentifier("timeline.textTemplate." + t.id)
          }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        if !searching, favoritesOnly, shown.isEmpty {
          Text("Press and hold a template to add it to Favorites").font(.footnote).foregroundStyle(VA.dim).padding(.top, 8)
        }
      }
    }
    .padding(.top, 6)
    .onAppear { if model.textTemplateSearchOnOpen { model.textTemplateSearchOnOpen = false; searching = true } }
  }
}
