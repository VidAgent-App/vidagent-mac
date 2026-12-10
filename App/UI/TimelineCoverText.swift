// The cover's Text: the Text tab is an "Enter text" field over a row of tabs and the open tab's grid (Text template:
// Default and a dozen looks made from the caption looks, each tile drawn with its own words; Trending fonts: about a
// dozen display and handwritten faces, each name drawn in itself). A template tapped with nothing selected adds a text
// in its look with its words, a template tapped with a text selected restyles it, and Style (the text's tools) opens
// the tab on the text's template. A font tapped with nothing selected adds a text in the middle of the cover with the
// keyboard up, and what's typed redraws on the cover at once (Return for a new line, ✓ or a tap elsewhere to finish; a
// new text left empty is dropped; one undo step each time it's typed in); with a text selected it changes the text's
// font. The selected text's pencil swaps the panel for its tools: Add text, Edit, Style, Duplicate, Delete. The box on
// the canvas (move, size, turn) is CoverLayersView's.
import SwiftUI
import VideoAgentCore

enum CoverFonts {
  /// The Text tab's Trending fonts: display and handwritten faces the app carries, so none waits on a download.
  static let trending = ["Bangers", "Bebas Neue", "Anton", "Archivo Black", "Montserrat", "Lilita One", "Titan One", "Bungee",
                         "Pacifico", "Yellowtail", "Permanent Marker", "Caveat"]
  /// The motion runtime's faces texts can be set in (bundled with the app for captions): their file and weight, the
  /// one a timeline text downloading the family is drawn in (near bold, FontDownloads.textFace), so it looks the same.
  static let bundled: [String: (file: String, weight: Double?)] = [
    "Bangers": ("Bangers.ttf", nil), "Bebas Neue": ("BebasNeue-Regular.ttf", nil), "Lilita One": ("LilitaOne-Regular.ttf", nil),
    "Titan One": ("TitanOne-Regular.ttf", nil), "Bungee": ("Bungee-Regular.ttf", nil), "Pacifico": ("Pacifico-Regular.ttf", nil),
    "Yellowtail": ("Yellowtail-Regular.ttf", nil), "Caveat": ("Caveat.ttf", 700), "Poppins": ("Poppins-Bold.ttf", nil),
    "Rubik": ("Rubik.ttf", 700), "DM Serif Display": ("DMSerifDisplay-Regular.ttf", nil),
  ].merging(RuntimeFonts.table.mapValues { (file: $0.file, weight: $0.weight) }) { own, _ in own }
  static let hidden: Set<String> = ["Google Sans", "Google Sans Code", "Google Sans Flex", "IBM Plex Sans", "IBM Plex Sans Arabic", "IBM Plex Sans Condensed",
    "IBM Plex Sans Devanagari", "IBM Plex Sans Hebrew", "IBM Plex Sans JP", "IBM Plex Sans KR", "IBM Plex Sans Thai", "IBM Plex Sans Thai Looped",
    "IBM Plex Serif", "LINE Seed JP", "Mozilla Headline", "Mozilla Text", "Red Hat Display", "Red Hat Mono", "SUSE", "SUSE Mono",
    "Ubuntu", "Ubuntu Condensed", "Ubuntu Mono", "Ubuntu Sans", "Ubuntu Sans Mono"]
}

/// A text template: a look for a cover text, made from one of the caption looks (named after it), with the
/// words it shows on its tile and puts in a new text.
struct CoverTemplate: Identifiable {
  let id: String, name: String
  /// Its tile's words and a new text's (nil: Default, an empty text to type).
  let words: String?
  let font: String?
  let size: Double
  let rotate: Double
  let look: Cover.Look

  /// Default first, then the others.
  static let all: [CoverTemplate] = [
    CoverTemplate(id: "default", name: "Default", words: nil, font: nil, size: Cover.textSize, rotate: 0,
                  look: Cover.Look(fill: "#FFFFFF", shadow: [0, 0.04, 0.14], shadowColor: "#000000")),
    CoverTemplate(id: "black-tag", name: "Black tag", words: "Real talk", font: "Poppins", size: 0.08, rotate: -3,
                  look: Cover.Look(fill: "#FFFFFF", box: "#000000", boxRadius: 0, boxPad: [0.18, 0.06], spacing: -0.02)),
    CoverTemplate(id: "punch", name: "Punch", words: "Must try", font: "Poppins", size: 0.085, rotate: 0,
                  look: Cover.Look(fill: "#FFFFFF", outline: 0.07, outlineColor: "#000000", shadow: [-0.04, 0.04, 0.2], shadowColor: "#000000", letterCase: "upper")),
    CoverTemplate(id: "fat-outline", name: "Fat outline", words: "Wait for it", font: "Rubik", size: 0.085, rotate: 0,
                  look: Cover.Look(fill: "#FFFFFF", outline: 0.1, outlineColor: "#000000", glow: 0.2, glowColor: "#FFFFFF", letterCase: "upper")),
    CoverTemplate(id: "sunset", name: "Sunset", words: "Big news", font: "Archivo Black", size: 0.09, rotate: 0,
                  look: Cover.Look(gradient: ["#FFD000", "#FF3D7F"], angle: 180, outline: 0.05, outlineColor: "#1A1A1A",
                                   outline2: 0.04, outline2Color: "#FFFFFF", letterCase: "upper")),
    CoverTemplate(id: "yellow-tape", name: "Yellow tape", words: "New drop", font: "Poppins", size: 0.08, rotate: 0,
                  look: Cover.Look(fill: "#000000", box: "#FCFD00", boxRadius: 0, boxPad: [0.3, 0.12], letterCase: "upper")),
    CoverTemplate(id: "pink-pill", name: "Pink pill", words: "Day 1", font: "Poppins", size: 0.08, rotate: -6,
                  look: Cover.Look(fill: "#000000", box: "#E53268", boxRadius: 0.6, boxPad: [0.45, 0.15])),
    CoverTemplate(id: "poster", name: "Poster", words: "Top 3", font: "Bebas Neue", size: 0.12, rotate: 0,
                  look: Cover.Look(fill: "#FFFFFF", shadow: [0.05, 0.05, 0], shadowColor: "#000000", letterCase: "upper")),
    CoverTemplate(id: "golden-serif", name: "Golden serif", words: "Worth it", font: "DM Serif Display", size: 0.095, rotate: 0,
                  look: Cover.Look(fill: "#FFFFFF", glow: 0.16, glowColor: "#FDE400")),
    CoverTemplate(id: "retro-gold", name: "Retro gold", words: "Golden hour", font: "DM Serif Display", size: 0.09, rotate: 0,
                  look: Cover.Look(fill: "#FDC515", outline: 0.025, outlineColor: "#F5C944", shadow: [0.05, 0.05, 0], shadowColor: "#FD6000")),
    CoverTemplate(id: "violet-glow", name: "Violet glow", words: "Game changer", font: "Poppins", size: 0.08, rotate: -5,
                  look: Cover.Look(fill: "#FFFFFF", outline: 0.06, outlineColor: "#7E12FF", glow: 0.26, glowColor: "#7E12FF", letterCase: "upper")),
    CoverTemplate(id: "bungee-pop", name: "Bungee pop", words: "Level up", font: "Bungee", size: 0.085, rotate: 0,
                  look: Cover.Look(fill: "#FFFFFF", shadow: [-0.042, 0.042, 0.042], shadowColor: "#00000040", letterCase: "upper")),
    CoverTemplate(id: "surf-script", name: "Surf script", words: "Summer vibes", font: "Pacifico", size: 0.09, rotate: 0,
                  look: Cover.Look(fill: "#FFFFFF", shadow: [0, 0, 0.22], shadowColor: "#00000080")),
  ]

  static func named(_ id: String?) -> CoverTemplate? { all.first { $0.id == id } }

  /// The tiles' pictures: each template drawn with its own words.
  @MainActor private static var tiles: [String: UIImage] = [:]
  /// Its tile: its words (or its name) drawn in its look, small.
  @MainActor var picture: UIImage? {
    if let img = Self.tiles[id] { return img }
    var l = Cover.Layer(kind: .text, size: 0.16, text: words ?? name)
    l.font = font; l.look = look
    guard let made = CoverPainter.text(l, frameWidth: 300) else { return nil }
    let img = UIImage(cgImage: made.image)
    Self.tiles[id] = img
    return img
  }
}

/// The Text tab: the field, the tabs, the grid.
struct CoverTextPanel: View {
  let model: CoverEditorModel
  @FocusState private var focused: Bool
  @MainActor private static var faces: [String: Font] = [:]

  var body: some View {
    VStack(spacing: 10) {
      HStack(spacing: 6) {
        TextField("Enter text", text: Binding(get: { model.selectedText?.text ?? "" }, set: { model.type($0) }), axis: .vertical)
          .lineLimit(1...3)
          .focused($focused)
          .font(.body).foregroundStyle(VA.text)
          .padding(.horizontal, 12).padding(.vertical, 9)
          .background(VA.card, in: RoundedRectangle(cornerRadius: 10))
          .accessibilityIdentifier("cover.textField")
        if focused {
          Button { focused = false } label: {
            Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
          }
          .accessibilityLabel("Done")
          .accessibilityIdentifier("cover.textDone")
        }
      }
      .padding(.horizontal, 12)
      if !focused {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 18) {
            ForEach(CoverEditorModel.TextTab.allCases, id: \.self) { t in
              let on = model.textTab == t
              Button { model.textTab = t } label: {
                Text(t.rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(on ? VA.text : VA.dim).frame(minHeight: 30)
              }
              .buttonStyle(.plain)
              .accessibilityAddTraits(on ? .isSelected : [])
              .accessibilityIdentifier("cover.textTab.\(t)")
            }
          }
          .padding(.horizontal, 14)
        }
        ScrollViewReader { grid in
          ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
              switch model.textTab {
              case .templates: ForEach(CoverTemplate.all) { template($0).id("template." + $0.id) }
              case .fonts: ForEach(CoverFonts.trending, id: \.self) { tile($0) }
              }
            }
            .padding(.horizontal, 12).padding(.bottom, 8)
          }
          .onAppear { showTemplate(grid) }
          .onChange(of: model.textTab) { _, _ in showTemplate(grid) }
        }
      }
    }
    .padding(.top, 12)
    .onChange(of: focused) { _, f in
      model.typingText = f
      if f { model.beginTyping() } else { model.endTyping() }
    }
    .onChange(of: model.wantsTyping) { _, w in if w { focused = true; model.wantsTyping = false } }
    // a tap off the text (or its ✕) while typing: the typing's done, the keyboard goes
    .onChange(of: model.selected) { _, s in if s == nil { focused = false } }
    .onAppear {
      // a text added from another tab (or the tools' Edit): the keyboard as soon as the field's here
      if model.wantsTyping { DispatchQueue.main.async { focused = true; model.wantsTyping = false } }
    }
    .onDisappear {
      model.typingText = false
      model.endTyping()
    }
  }

  private func showTemplate(_ grid: ScrollViewProxy) {
    guard model.textTab == .templates, let id = model.selectedText?.template else { return }
    DispatchQueue.main.async { grid.scrollTo("template." + id, anchor: .center) }
  }

  /// A template, drawn with its own words (Default: its name); the selected text's is outlined, Default with nothing
  /// selected (a text in a look of its own, the AI's, none).
  private func template(_ t: CoverTemplate) -> some View {
    let on = model.selectedText.map { $0.template == t.id } ?? (t.id == "default")
    return Button { model.pickTemplate(t) } label: {
      ZStack {
        RoundedRectangle(cornerRadius: 8).fill(VA.card)
        if let img = t.picture { Image(uiImage: img).resizable().scaledToFit().padding(6) }
      }
      .frame(height: 64)
      .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? VA.text : .clear, lineWidth: 1.5))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(t.name)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("cover.template." + t.id)
  }

  /// A font, its name drawn in it; the selected text's is outlined.
  private func tile(_ name: String) -> some View {
    let on = model.selectedText.map { ($0.font ?? Graphics.textFonts[0].name) == name } ?? false
    return Button { model.pickFont(name) } label: {
      Text(name).font(face(name)).foregroundStyle(VA.text)
        .lineLimit(1).minimumScaleFactor(0.4).padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(VA.card, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? VA.text : .clear, lineWidth: 1.5))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(name)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("cover.font." + name.replacingOccurrences(of: " ", with: ""))
  }

  private func face(_ name: String) -> Font {
    if let f = Self.faces[name] { return f }
    let f = Font(Graphics.textFont(name, 15))
    Self.faces[name] = f
    return f
  }
}

/// The selected text's tools, from its box's pencil: Add text, Edit (the keyboard on its words), Style (the Text
/// panel on its font), Duplicate, Delete.
struct CoverTextTools: View {
  let model: CoverEditorModel
  private static let swatches = ["#ffffff", "#000000", "#ffd60a", "#ff3b30", "#34c759", "#0a84ff", "#bf5af2", "#ff9f0a"]

  var body: some View {
    VStack(spacing: 12) {
      HStack(spacing: 0) {
        tool("Add text", "plus") { model.addText() }
        tool("Edit", "pencil") { model.textTools = false; model.tab = .text; model.wantsTyping = true }   // whichever tab was open
        tool("Style", "textformat") { model.textTools = false; model.tab = .text; model.textTab = .templates }
        tool("Duplicate", "plus.square.on.square") { if let id = model.selected { model.duplicateLayer(id) } }
        tool("Delete", "trash") { if let id = model.selected { model.deleteLayer(id) } }
      }
      if let layer = model.selectedText {
        VStack(spacing: 10) {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
              ForEach(Self.swatches, id: \.self) { hex in
                let active = (layer.look?.fill ?? layer.color ?? "#ffffff").lowercased() == hex
                Button { model.setTextColor(hex) } label: {
                  Circle()
                    .fill(Color(uiColor: CoverBackgroundPreset.uiColor(hex)))
                    .frame(width: 26, height: 26)
                    .overlay { Circle().strokeBorder(active ? VA.gold : Color.white.opacity(0.25), lineWidth: active ? 2 : 1) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Color \(hex)")
              }
              Divider().frame(height: 20).padding(.horizontal, 2)
              ForEach([("left", "text.alignleft"), ("center", "text.aligncenter"), ("right", "text.alignright")], id: \.0) { align, icon in
                let active = (layer.align ?? "center") == align
                Button { model.setTextAlign(align) } label: {
                  Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(active ? .black : VA.text)
                    .frame(width: 30, height: 28)
                    .background(active ? VA.gold : VA.card, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Align \(align)")
              }
              Button { model.toggleTextBox() } label: {
                let boxOn = layer.look?.box != nil
                HStack(spacing: 4) {
                  Image(systemName: "rectangle.fill").font(.system(size: 11))
                  Text("Box").font(.caption2.weight(.semibold))
                }
                .foregroundStyle(boxOn ? .black : VA.text)
                .padding(.horizontal, 9).frame(height: 28)
                .background(boxOn ? VA.gold : VA.card, in: RoundedRectangle(cornerRadius: 6))
              }
              .buttonStyle(.plain)
              .accessibilityLabel("Text background box")
            }
            .padding(.horizontal, 4)
          }
          CoverOpacityRuler(model: model, id: layer.id, opacity: layer.opacity ?? 1)
            .padding(.horizontal, 6)
        }
      }
    }
    .padding(.horizontal, 10).padding(.vertical, 14)
  }

  private func tool(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 6) {
        Image(systemName: icon).font(.system(size: 17, weight: .medium))
          .frame(width: 46, height: 46).background(VA.card, in: Circle())
        Text(title).font(.caption2).lineLimit(2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
      }
      .foregroundStyle(VA.text).frame(maxWidth: .infinity)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("cover.textTool." + title.replacingOccurrences(of: " ", with: ""))
  }
}
