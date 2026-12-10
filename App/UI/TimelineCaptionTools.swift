// The captions lane's tools: the caption at the playhead on the preview (tap to select it, double tap for its words;
// selected, it's boxed with delete, edit, duplicate and size corners, drags anywhere and pinches, and every caption
// moves and sizes with it), Edit captions (every caption as a list: tap a time to go there, tap the words to fix them;
// Select for Style or Delete on several) and Style (its words, the caption styles, fonts, colours and animations, for
// this caption or, with Apply to all, every caption). What they change is kept in the edit
// (TimelineCutCaptions.swift).
import SwiftUI
import UniformTypeIdentifiers
import VideoAgentCore

/// The caption at the playhead over the preview: tap to select it, double tap to type its words; selected, it's boxed
/// with ✕ (delete), edit (its words in Style), duplicate and a corner to drag to size it, drags anywhere and pinches to
/// size, and every caption of the set follows.
struct CaptionBox: View {
  let model: TimelineEditorModel
  /// The edit button: Style with its words' field focused.
  let edit: (String) -> Void
  @State private var drag: CGSize = .zero
  @State private var pinch: CGFloat = 1
  @State private var twist: Double = 0
  /// A pinch or twist is under way: the drag that comes with it doesn't also move the captions (two steps for one gesture).
  @State private var pinching = false
  @State private var twisting = false
  /// The last tap on a caption: a second one on it soon after is a double tap.
  @State private var lastTap: (key: String, at: Date)?

  var body: some View {
    GeometryReader { g in
      let k = g.size.width / model.frameSize.width
      if let idx = model.captionLines.indices.last(where: {
        let l = model.captionLines[$0]
        return model.time >= l.start && model.time < l.end && !model.isCaptionLineHidden(at: $0)
      }), let box = model.captionLines[idx].box {
        let line = model.captionLines[idx]
        let locked = model.isRowLocked(.caption, row: model.clampedRow(.caption, index: idx))
        let selected = model.selectedCaption == line.key, picked = model.multiCaptions.contains(line.key)
        let currentRot = model.cut.captionPlaced(line: line, at: model.time).rotate
        let words = model.selectedCaptionBounds.flatMap { $0.key == line.key && selected ? $0.rect.insetBy(dx: -8, dy: -6) : nil }
        let r = words ?? CGRect(x: box.x * k, y: box.y * k, width: box.w * k, height: box.h * k)
        let w = r.width * (selected ? pinch : 1), h = r.height * (selected ? pinch : 1)
        Rectangle().fill(Color.white.opacity(0.001))
          .frame(width: w, height: h)
          .overlay {
            if picked { Rectangle().strokeBorder(.white, lineWidth: 1).allowsHitTesting(false) }   // (picked with others: a thin frame)
            if selected {
              Rectangle().strokeBorder(.white, lineWidth: 1)
              if twisting {
                Text("\(Int((currentRot + twist).rounded()))°")
                  .font(.caption2.weight(.semibold).monospacedDigit()).foregroundStyle(.white)
                  .padding(.horizontal, 7).padding(.vertical, 3)
                  .background(Color.black.opacity(0.75), in: Capsule())
                  .offset(y: -h / 2 - 22)
                  .allowsHitTesting(false)
              }
              if !locked {
                corner("xmark", .topLeading, id: "timeline.captionBoxDelete") { model.deleteCaptions([line.key]) }
                corner("pencil", .topTrailing, id: "timeline.captionBoxEdit") { edit(line.key) }
                corner("plus.square.on.square", .bottomLeading, id: "timeline.captionBoxDuplicate") { model.duplicateCaption() }
                sizer(line, r: r)
              }
            }
          }
          .rotationEffect(.degrees(selected ? twist : 0))
          .onTapGesture {
            model.pause()
            // a second tap on it soon after opens its words (the edit button's Style with its words' field); a single tap
            // isn't held back waiting to see whether another comes
            if !locked, let last = lastTap, last.key == line.key, Date().timeIntervalSince(last.at) < 0.4 {
              lastTap = nil
              model.selectedCaption = line.key
              edit(line.key)
              return
            }
            lastTap = (line.key, Date())
            model.selectedCaption = selected ? nil : line.key
          }
          .gesture(selected && !locked ? DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { drag = $0.translation }
            .onEnded { v in
              drag = .zero
              if pinching || twisting { pinching = false; twisting = false; return }
              model.placeCaption(line.key, dx: v.translation.width / k, dy: v.translation.height / k); model.endCaptionDrag("Move caption")
            } : nil)
          .simultaneousGesture(selected && !locked ? MagnifyGesture().onChanged { pinch = $0.magnification; if abs(pinch - 1) > 0.02 { pinching = true } }
            .onEnded { v in
              pinch = 1; model.scaleCaption(line.key, v.magnification); model.endCaptionDrag("Size caption")
              // (the drag ends with it or just after; a drag on its own later moves them again)
              DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { pinching = false }
            } : nil)
          .simultaneousGesture(selected && !locked ? RotateGesture().onChanged { v in
            let deg = v.rotation.degrees
            if abs(deg) > 1.5 { twisting = true }
            if twisting { twist = deg }
          }.onEnded { v in
            let deg = twist
            twist = 0
            if twisting {
              model.rotateCaption(line.key, delta: deg)
              model.endCaptionDrag("Rotate caption")
              DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { twisting = false }
            }
          } : nil)
          .position(x: r.midX + (selected ? drag.width : 0), y: r.midY + (selected ? drag.height : 0))
          .accessibilityElement(children: .contain)
          .accessibilityLabel("Caption on screen: \(line.text)")
          .accessibilityValue(model.captionSecondLine(line) ?? "")     // (a translated second line under it, when the captions have one)
          .accessibilityAddTraits(selected || picked ? [.isButton, .isSelected] : .isButton)
          .accessibilityIdentifier("timeline.captionOnScreen")
      }
    }
  }

  private func corner(_ icon: String, _ at: Alignment, id: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
        .frame(width: 24, height: 24).background(Color(white: 0.16), in: Circle())
        .padding(4).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: at)
    .offset(x: at.horizontal == .leading ? -15 : 15, y: at.vertical == .top ? -15 : 15)
    .accessibilityIdentifier(id)
  }

  /// The bottom-right corner: dragged away from the middle, the caption gets bigger.
  private func sizer(_ line: TimelineCaption, r: CGRect) -> some View {
    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
      .frame(width: 24, height: 24).background(Color(white: 0.16), in: Circle())
      .padding(4).contentShape(Rectangle())
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
      .offset(x: 15, y: 15)
      .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
        .onChanged { v in pinch = max(0.3, 1 + (v.translation.width + v.translation.height) / max(80, r.width + r.height)) }
        .onEnded { _ in let s = pinch; pinch = 1; model.scaleCaption(line.key, s); model.endCaptionDrag("Size caption") })
      .accessibilityIdentifier("timeline.captionBoxSize")
  }
}

/// Edit captions: every caption as a row (its time, its words), the one at the playhead lit. Tap the time to go there,
/// the words to fix them (Return keeps them, one undo step). Select picks several for Style or Delete.
struct CaptionListPanel: View {
  let model: TimelineEditorModel
  let close: () -> Void
  /// Style for these captions.
  let style: ([String]) -> Void
  /// The list's last two rows: a subtitle file brought in as captions, or the captions saved as one.
  var importSubtitles: () -> Void = {}
  var saveSubtitles: () -> Void = {}
  var highlight: () -> Void = {}
  var openAutoCaptions: (() -> Void)? = nil
  var addManualCaptions: (() -> Void)? = nil
  @State private var selecting = false
  @State private var removing = false
  @State private var picked: Set<String> = []
  @State private var editing: String?
  @State private var draft = ""
  @FocusState private var focused: Bool

  var body: some View {
    if removing { FillerWordsPage(model: model) { removing = false } } else { list }
  }

  /// A row: a caption made from speech (its key), or one typed, pasted or brought in from a file (a text: `text:<index>`),
  /// in time order.
  private struct Row: Identifiable {
    let id: String, start: Double, end: Double, text: String
    let line: TimelineCaption?
    var textIndex: Int? { line == nil ? Int(id.dropFirst(5)) : nil }
  }
  private var rows: [Row] {
    // (captions from speech only while this device can change them: their words are here)
    let spoken = model.captionsEditable ? model.captionLines.map { Row(id: $0.key, start: $0.start, end: $0.end, text: $0.text, line: $0) } : []
    let typed = model.cut.captionTexts.map { j in
      let t = model.cut.texts[j]
      return Row(id: "text:\(j)", start: t.from, end: t.to, text: t.lines.joined(separator: " "), line: nil)
    }
    return (spoken + typed).sorted { $0.start < $1.start }
  }

  private var list: some View {
    let lines = rows
    let now = lines.last { model.time >= $0.start && model.time < $0.end }?.id
    return VStack(spacing: 0) {
      ZStack {
        Text(selecting ? "Select" : "Edit captions").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        HStack(spacing: 8) {
          if selecting {
            Button("Cancel") { selecting = false; picked = [] }.foregroundStyle(VA.text)
              .accessibilityIdentifier("timeline.captionsSelectCancel")
          }
          Spacer()
          if selecting {
            Button("Done") { selecting = false; picked = [] }.foregroundStyle(picked.isEmpty ? VA.dim : VA.text).disabled(picked.isEmpty)
          } else {
            Button { commit(); close() } label: {
              Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Done")
            .accessibilityIdentifier("timeline.captionsDone")
          }
        }
      }
      .padding(.horizontal, 12).frame(height: 44)
      Rectangle().fill(VA.line).frame(height: 1)
      if selecting {
        Text("\(picked.count) selected").font(.caption).foregroundStyle(VA.dim).frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 16).padding(.vertical, 6)
      }
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(spacing: 0) {
            ForEach(lines) { line in row(line, lit: line.id == now).id(line.id) }
            if !selecting {
              fileRow("Import subtitles (.srt)", "square.and.arrow.down", id: "timeline.subtitlesImport", importSubtitles)
              fileRow("Save subtitles (.srt)", "square.and.arrow.up", id: "timeline.subtitlesSave", saveSubtitles)
                .disabled(lines.isEmpty)
            }
          }
        }
        .onChange(of: now) { if let now, editing == nil { withAnimation { proxy.scrollTo(now, anchor: .center) } } }
        // the caption being typed kept in sight as the panel gets shorter
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { _ in if let editing { proxy.scrollTo(editing) } }
        .onChange(of: editing) { if let editing { withAnimation { proxy.scrollTo(editing) } } }
        // the typed captions renumbered under the list (an undo, a delete elsewhere): what was being typed or picked by
        // number is let go, so it can't land on another
        .onChange(of: model.cut.captionTexts) {
          if editing?.hasPrefix("text:") == true { editing = nil; focused = false }
          picked = picked.filter { !$0.hasPrefix("text:") }
        }
      }
      Rectangle().fill(VA.line).frame(height: 1)
      HStack(spacing: 0) {
        if selecting {
          let everything = !lines.isEmpty && picked.count == lines.count
          bottom(everything ? "Deselect all" : "Select all", "checklist", id: "timeline.captionsSelectAll") { picked = everything ? [] : Set(lines.map(\.id)) }
          // (Style is the speech captions' sheet: a typed caption is styled as a text, from its own row)
          let spoken = lines.compactMap(\.line).map(\.key).filter(picked.contains)
          bottom("Style", "textformat.alt", id: "timeline.captionsStyle") { style(spoken) }
            .disabled(spoken.isEmpty)
          bottom("Delete", "trash", id: "timeline.captionsDelete") {
            model.deleteListedCaptions(keys: Set(spoken), texts: Set(lines.filter { picked.contains($0.id) }.compactMap(\.textIndex)))
            picked = []
          }
            .disabled(picked.isEmpty)
        } else {
          bottom("Select", "checkmark.square", id: "timeline.captionsSelect", width: 84) { commit(); selecting = true }
          bottom("Highlight", "highlighter", id: "timeline.captionsHighlight", width: 84) { commit(); highlight() }
            .disabled(!model.captionsEditable || model.captionLines.isEmpty)
          bottom("Remove filler words", "text.badge.minus", id: "timeline.captionsRemoveFillers", width: 130) { commit(); removing = true }
            .disabled(!model.captionsEditable || model.captionLines.isEmpty)
          Spacer()
        }
      }
      .padding(.horizontal, 10)
    }
    .background(VA.card)
  }

  private func row(_ line: Row, lit: Bool) -> some View {
    HStack(spacing: 10) {
      if selecting {
        Image(systemName: picked.contains(line.id) ? "checkmark.circle.fill" : "circle")
          .foregroundStyle(picked.contains(line.id) ? VA.gold : VA.dim)
      }
      Button { model.scrub(to: line.start + 0.01) } label: {
        HStack(spacing: 5) {
          if !selecting { Image(systemName: "play.fill").font(.system(size: 9)) }
          Text(TimelineEditor.clock(line.start)).font(.caption.monospacedDigit())
        }
        .foregroundStyle(lit ? VA.text : VA.dim)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Go to \(TimelineEditor.clock(line.start))")
      if editing == line.id {
        TextField("", text: $draft)
          .font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
          .focused($focused)
          .onSubmit { commit() }
          .accessibilityIdentifier("timeline.captionField")
      } else {
        Text(line.text).font(.subheadline.weight(lit ? .semibold : .regular)).foregroundStyle(lit ? VA.text : VA.text.opacity(0.8))
          .frame(maxWidth: .infinity, alignment: .leading)
          .contentShape(Rectangle())
          .onTapGesture {
            if selecting { picked.formSymmetricDifference([line.id]); return }
            commit()
            model.pause(); model.scrub(to: line.start + 0.01)
            editing = line.id; draft = line.text; focused = true
          }
          .accessibilityAddTraits(.isButton)
          .accessibilityIdentifier("timeline.captionRow.\(rows.firstIndex { $0.id == line.id } ?? 0)")
      }
    }
    .padding(.horizontal, 16).padding(.vertical, 11)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(lit ? VA.text.opacity(0.07) : .clear)
    .contentShape(Rectangle())
    .onTapGesture { if selecting { picked.formSymmetricDifference([line.id]) } }
  }

  private func fileRow(_ title: String, _ icon: String, id: String, _ action: @escaping () -> Void) -> some View {
    Button { commit(); action() } label: {
      Label(title, systemImage: icon).font(.subheadline).foregroundStyle(VA.text)
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 12)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
  }

  /// The words being typed, kept (one undo step when they changed).
  private func commit() {
    guard let key = editing else { return }
    editing = nil; focused = false
    if key.hasPrefix("text:"), let j = Int(key.dropFirst(5)) { model.editCaptionText(j, draft); return }
    guard let line = model.captionLines.first(where: { $0.key == key }), draft != line.text else { return }
    model.editCaption(line, draft)
  }

  private func bottom(_ title: String, _ icon: String, id: String, width: CGFloat = 84, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 4) {
        Image(systemName: icon).font(.system(size: 17))
        Text(title).font(.caption2).lineLimit(1)
      }
      .foregroundStyle(VA.text).frame(width: width, height: 52)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
  }
}

/// Style for captions: the caption's words in a field at the top (one caption) with the check that closes it, the tabs
/// Templates (the caption styles, by group), Fonts (the fonts the render has), Styles (the colours the style takes,
/// its outline and shadow when it has them, the size) and Animations (how a caption and its words come in, when the
/// style has them), and under them Apply to all: every caption takes the change, else only these. Each pick, and each
/// drag of the size, is one undo step.
struct CaptionStylePanel: View {
  let model: TimelineEditorModel
  let keys: [String]
  /// Its words' field focused when it opens (the preview's edit button).
  var typing = false
  /// The eyedropper: gives the colour picked from the picture to its closure.
  var eyedrop: (@escaping (String) -> Void) -> Void = { _ in }
  let done: () -> Void
  @State private var all = true
  @State private var filter = "All"
  @State private var templateQuery = ""
  @State private var tab = Tab.templates
  private var visibleTabs: [Tab] {
    return Tab.allCases
  }
  @State private var size: Double?
  @State private var lookDrag: (key: String, value: Double)?
  @State private var rotationDrag: Double?
  @State private var opacityDrag: Double?
  /// Styles' part (Text, Stroke…), Effects' part (Glow, Gradient…), Accent's part (Words, Keywords, Emojis) and Animations' kind on show.
  @State private var stylePart = "Text"
  @State private var effectPart = "Glow"
  @State private var accentPart = "Words"
  /// The caption Animations' Search (its words) and Favourites (kept on the device, by tile).
  @State private var animSearching = false
  @State private var animQuery = ""
  @State private var animFavouritesOnly = false
  @AppStorage("timelineCaptionAnimFavourites") private var captionAnimFavourites = ""
  @State private var addingFont = false
  @State private var fontProblem: String?
  @State private var removingFont: MyFonts.Font?
  @State private var draft = ""
  @FocusState private var focused: Bool
  enum Tab: String, CaseIterable {
    case templates = "Templates", fonts = "Fonts", styles = "Styles", effects = "Effects", animations = "Animations", accent = "Accent", presets = "Presets"
  }
  static let tile = Color(white: 0.2)
  /// The colours offered: white first.
  static let colors = ["#FFFFFF", "#111111", "#FFD60A", "#FF9F0A", "#FF3B30", "#FF2D92", "#BF5AF2", "#0A84FF", "#64D2FF", "#30D158"]
  /// Gradient fill presets for captions.
  static let gradientPresets: [(id: String, name: String, colors: [String])] = [
    ("none", "None", []),
    ("sunset", "Sunset", ["#FF5E62", "#FF9966"]),
    ("gold", "Gold", ["#FFF3B0", "#FFD60A", "#FF9F0A"]),
    ("cyber", "Cyber", ["#00E5FF", "#BF5AF2"]),
    ("neon", "Neon", ["#FF2D92", "#FFD60A"]),
    ("ocean", "Ocean", ["#64D2FF", "#0A84FF"]),
    ("fire", "Fire", ["#FFD60A", "#FF3B30"]),
    ("mint", "Mint", ["#30D158", "#64D2FF"]),
  ]
  /// Active-word highlight modes.
  static let highlightModes: [(id: String, label: String)] = [
    ("default", "Default"), ("none", "Off"), ("color", "Color"), ("pill", "Pill"),
    ("karaoke", "Karaoke"), ("underline", "Underline"), ("pop", "Pop"),
  ]

  var body: some View {
    let line = model.captionLines.first { keys.contains($0.key) }
    VStack(spacing: 0) {
      HStack(spacing: 8) {
        if keys.count == 1, let line {
          TextField("Caption", text: $draft)
            .font(.subheadline).foregroundStyle(VA.text)
            .padding(.horizontal, 12).frame(height: 36)
            .background(VA.bg, in: RoundedRectangle(cornerRadius: 8))
            .focused($focused)
            .onSubmit { commit(line) }
            .onAppear { draft = line.text; if typing { focused = true } }
            .onChange(of: line.text) { if !focused { draft = line.text } }
            .accessibilityIdentifier("timeline.captionStyleText")
        } else {
          Text("\(keys.count) captions").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text).frame(maxWidth: .infinity, alignment: .leading)
        }
        Button { if let line, keys.count == 1 { commit(line) }; done() } label: {
          Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Done")
        .accessibilityIdentifier("timeline.captionStyleDone")
      }
      .padding(.leading, 12).padding(.trailing, 4).padding(.top, 4)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 18) {
          ForEach(visibleTabs, id: \.self) { k in
            Button { tab = k } label: {
              Text(k.rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(tab == k ? VA.text : VA.dim)
                .padding(.vertical, 8)
                .overlay(alignment: .bottom) { if tab == k { Capsule().fill(VA.gold).frame(width: 18, height: 2) } }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(tab == k ? .isSelected : [])
            .accessibilityIdentifier("timeline.captionStyleTab.\(k.rawValue.lowercased())")
          }
        }
        .padding(.horizontal, 16)
      }
      Rectangle().fill(VA.line).frame(height: 1)
      if tab == .templates { groupRow }
      if tab != .accent || accentPart != "Words" {
        Button { all.toggle() } label: {
          HStack(spacing: 6) {
            Image(systemName: all ? "checkmark.circle.fill" : "circle").font(.system(size: 16))
              .symbolRenderingMode(.palette).foregroundStyle(all ? Color.black : VA.dim, all ? VA.gold : VA.dim)
            Text(tab == .animations ? "Apply to all main captions" : "Apply to all captions").font(.footnote).foregroundStyle(VA.text)
          }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .accessibilityAddTraits(all ? .isSelected : [])
        .accessibilityIdentifier("timeline.captionStyleAll")
      }
      switch tab {
      case .templates: styles(current: line?.style)
      case .fonts: fonts(line)
      case .styles: colors(line)
      case .effects: effects(line)
      case .animations: animations(line)
      case .accent: accent(line)
      case .presets: CaptionPresetsGrid(model: model, keys: keys, all: all)
      }
      Spacer(minLength: 0)
    }
    .background(VA.card)
    .fileImporter(isPresented: $addingFont, allowedContentTypes: [.font, UTType(filenameExtension: "ttf") ?? .font, UTType(filenameExtension: "otf") ?? .font]) { result in
      guard case .success(let url) = result else { return }
      do {
        let f = try MyFonts.shared.add(url)
        model.lookCaptions(keys, change: ["fontFamily": f.name, "customFontFile": "mine/\(f.file)", "fontWeight": 700, "italic": false], all: all)
      } catch {
        fontProblem = error.localizedDescription
      }
    }
    .alert("Couldn't add the font", isPresented: Binding(get: { fontProblem != nil }, set: { if !$0 { fontProblem = nil } })) {
      Button("OK", role: .cancel) {}
    } message: { Text(fontProblem ?? "") }
    .confirmationDialog("Remove this font from VidAgent?", isPresented: Binding(get: { removingFont != nil }, set: { if !$0 { removingFont = nil } }), titleVisibility: .visible) {
      Button("Remove", role: .destructive) {
        if let f = removingFont { MyFonts.shared.remove([f.name]) }
        removingFont = nil
      }
      Button("Cancel", role: .cancel) { removingFont = nil }
    } message: {
      Text("Captions already set in it will fall back to the default font. The font file stays where it was on your Mac.")
    }
  }

  /// The words typed, kept (one undo step when they changed).
  private func commit(_ line: TimelineCaption) {
    focused = false
    let typed = draft.trimmingCharacters(in: .whitespaces)
    guard typed != line.text else { return }
    model.editCaption(line, typed)
  }

  private var groupRow: some View {
    VStack(spacing: 6) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 20) {
          let chips = CaptionCatalog.shared.filters
          ForEach(chips, id: \.self) { f in
            Button { filter = f } label: {
              Text(f).font(.subheadline.weight(filter == f ? .semibold : .regular)).foregroundStyle(filter == f ? VA.text : VA.dim)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(filter == f ? .isSelected : [])
          }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
      }
    }
  }

  @ViewBuilder private func styles(current: String?) -> some View {
    stylesGrid(current: current)
  }

  private func stylesGrid(current: String?) -> some View {
    let catalog = CaptionCatalog.shared
    return VStack(spacing: 0) {
      ScrollView {
        if styleList.isEmpty && filter == "Favorites" {
          Text("Click the star on any caption style to save it here.")
            .font(.footnote).foregroundStyle(VA.dim).multilineTextAlignment(.center)
            .frame(maxWidth: .infinity).padding(.vertical, 32).padding(.horizontal, 20)
        } else {
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(styleList, id: \.id) { s in
              let fav = catalog.isFavorite(s.id)
              ZStack(alignment: .topTrailing) {
                Button { model.styleCaptions(keys, s.id, all: all) } label: {
                  ZStack { Self.tile; CaptionWords(style: s, scale: 0.42).padding(.horizontal, 4) }
                    .aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(current == s.id ? VA.text : .clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(s.name)
                .accessibilityAddTraits(current == s.id ? .isSelected : [])
                .accessibilityIdentifier("timeline.captionStyle.\(s.id)")
                Button { catalog.toggleFavorite(s.id) } label: {
                  Image(systemName: fav ? "star.fill" : "star")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(fav ? VA.gold : .white.opacity(0.55))
                    .padding(5)
                    .background(Color.black.opacity(0.35), in: Circle())
                }
                .buttonStyle(.plain)
                .padding(4)
                .accessibilityLabel(fav ? "Remove \(s.name) from Favorites" : "Add \(s.name) to Favorites")
                .accessibilityIdentifier("timeline.captionStyleFav.\(s.id)")
              }
              .contextMenu {
                Button(fav ? "Remove from Favorites" : "Add to Favorites", systemImage: fav ? "star.slash" : "star") {
                  catalog.toggleFavorite(s.id)
                }
              }
            }
          }
          .padding(.horizontal, 12).padding(.bottom, 12)
        }
      }
    }
  }

  /// The fonts the render has, plus user-imported My fonts (.ttf/.otf) and inline Weight / Italic controls.
  private func fonts(_ line: TimelineCaption?) -> some View {
    let app = line?.appearance ?? [:]
    let current = app["fontFamily"] as? String
    let curItalic = (app["italic"] as? Bool) ?? false
    let curWeight = (app["fontWeight"] as? NSNumber)?.intValue ?? 700
    let activeOpt = current.flatMap { fam in model.captionFonts.first { $0.family == fam } }
    let availWeights = activeOpt.map { curItalic ? $0.italics : $0.weights } ?? []
    let mine = MyFonts.shared.fonts
    return ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        // Inline Weight & Italic for the current font family when variants exist
        if let opt = activeOpt, availWeights.count > 1 || (!opt.italics.isEmpty && !opt.weights.isEmpty) {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
              if !opt.italics.isEmpty && !opt.weights.isEmpty {
                pillChoice("Italic", active: curItalic) {
                  let nextIt = !curItalic
                  let choices = nextIt ? opt.italics : opt.weights
                  let nextW = choices.contains(curWeight) ? curWeight : (choices.min { abs($0 - curWeight) < abs($1 - curWeight) } ?? opt.weight)
                  model.lookCaptions(keys, change: ["fontFamily": opt.family, "customFontFile": NSNull(), "fontWeight": nextW, "italic": nextIt], all: all)
                }
                .accessibilityIdentifier("timeline.captionFont.italic")
              }
              if availWeights.count > 1 {
                ForEach(availWeights, id: \.self) { w in
                  pillChoice(CaptionEditor.weightName(w), active: curWeight == w) {
                    model.lookCaptions(keys, change: ["fontFamily": opt.family, "customFontFile": NSNull(), "fontWeight": w, "italic": curItalic], all: all)
                  }
                }
              }
            }
            .padding(.horizontal, 12)
          }
        }
        // My fonts (.ttf / .otf imported from Files)
        VStack(alignment: .leading, spacing: 6) {
          Text("My fonts").font(.caption.weight(.semibold)).foregroundStyle(VA.dim).padding(.horizontal, 12)
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            Button {
              #if DEBUG
              if let test = MyFonts.testFile {
                if let f = try? MyFonts.shared.add(test) {
                  model.lookCaptions(keys, change: ["fontFamily": f.name, "customFontFile": "mine/\(f.file)", "fontWeight": 700, "italic": false], all: all)
                }
                return
              }
              #endif
              addingFont = true
            } label: {
              Label("Add", systemImage: "plus").font(.footnote.weight(.semibold)).foregroundStyle(VA.text)
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(VA.bg, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("timeline.captionMyFontAdd")
            ForEach(mine) { f in
              let on = current == f.name && (app["customFontFile"] as? String) == "mine/\(f.file)"
              Button {
                model.lookCaptions(keys, change: ["fontFamily": f.name, "customFontFile": "mine/\(f.file)", "fontWeight": 700, "italic": false], all: all)
              } label: {
                Text(f.title).font(.footnote.weight(.semibold)).foregroundStyle(VA.text).lineLimit(1).minimumScaleFactor(0.6)
                  .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: 40)
                  .background(Self.tile, in: RoundedRectangle(cornerRadius: 6))
                  .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? VA.text : .clear, lineWidth: 2))
              }
              .buttonStyle(.plain)
              .contextMenu {
                Button("Remove", systemImage: "trash", role: .destructive) { removingFont = f }
              }
              .accessibilityLabel(f.title)
              .accessibilityAddTraits(on ? .isSelected : [])
              .accessibilityIdentifier("timeline.captionMyFont.\(f.name)")
            }
          }
          .padding(.horizontal, 12)
        }
        // Bundled renderer fonts
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
          ForEach(model.captionFonts, id: \.family) { f in
            let on = current == f.family && app["customFontFile"] == nil
            Button {
              model.lookCaptions(keys, change: ["fontFamily": f.family, "customFontFile": NSNull(), "fontWeight": f.weight, "italic": f.weights.isEmpty], all: all)
            } label: {
              Text(f.family).font(.custom(f.family, size: 16)).foregroundStyle(VA.text).lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: 40)
                .background(Self.tile, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? VA.text : .clear, lineWidth: 2))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(f.family)
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityIdentifier("timeline.captionFont.\(f.family.replacingOccurrences(of: " ", with: ""))")
          }
        }
        .padding(.horizontal, 12).padding(.bottom, 12)
      }
    }
  }

  /// Styles: Text, Highlight, Stroke, Background, Shadow, and Format — full typography, continuous stroke/shadow/background
  /// controls, alignment, spacing, case, monoline/multiline, words per caption, rotation, opacity, punctuation & pauses.
  private func colors(_ line: TimelineCaption?) -> some View {
    let style = line?.style ?? "", colors = model.captionColors(style), controls = model.captionControls(style), settings = model.captionSettings(style)
    let parts = Self.parts.filter { p in
      p.name == "Format"
        || (p.name == "Highlight" && controls.contains("highlightMode"))
        || colors.contains { $0.key == p.color }
        || (p.width.map(controls.contains) ?? false)
        || (p.name == "Stroke" && controls.contains("strokeWidth"))
        || (p.name == "Background" && controls.contains("backgroundBox"))
        || (p.name == "Shadow" && controls.contains("shadowParams"))
    }
    let part = parts.first { $0.name == stylePart } ?? parts.first
    let w = model.frameSize.width / 1080
    let shown = (line?.size).map { $0 / w } ?? 0
    let app = line?.appearance ?? [:]
    func appNum(_ k: String) -> Double? {
      if let d = app[k] as? NSNumber, CFGetTypeID(d) != CFBooleanGetTypeID() { return d.doubleValue }
      if let d = settings[k] as? NSNumber, CFGetTypeID(d) != CFBooleanGetTypeID() { return d.doubleValue }
      return nil
    }
    func appBool(_ k: String, default fallback: Bool = false) -> Bool {
      if let b = app[k] as? Bool { return b }
      if let b = settings[k] as? Bool { return b }
      return fallback
    }
    return ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 18) {
            ForEach(parts, id: \.name) { p in
              Button { stylePart = p.name } label: {
                Text(p.name).font(.footnote.weight(.medium)).foregroundStyle(p.name == part?.name ? VA.text : VA.dim)
              }
              .buttonStyle(.plain)
              .accessibilityAddTraits(p.name == part?.name ? .isSelected : [])
              .accessibilityIdentifier("timeline.captionStylePart.\(p.name.lowercased())")
            }
          }
        }
        if let part {
          switch part.name {
          case "Text":
            if let key = part.color, let c = colors.first(where: { $0.key == key }) {
              let now = (app[key] as? String) ?? c.value
              TextColorRow(current: now, eyedrop: { eyedrop { model.lookCaptions(keys, change: [key: $0], all: all) } },
                           pick: { model.lookCaptions(keys, change: [key: $0], all: all) }, idPrefix: "timeline.captionColor.\(key).")
            }
            sizeSlider(shown: shown)
          case "Highlight":
            if controls.contains("highlightMode") {
              let curMode = (app["highlightMode"] as? String) ?? (settings["highlightMode"] as? String) ?? "default"
              HStack(spacing: 8) {
                Text("Mode").font(.caption).foregroundStyle(VA.dim).frame(width: 64, alignment: .leading)
                ScrollView(.horizontal, showsIndicators: false) {
                  HStack(spacing: 6) {
                    ForEach(Self.highlightModes, id: \.id) { m in
                      pillChoice(m.label, active: curMode == m.id) {
                        model.lookCaptions(keys, change: ["highlightMode": m.id == "default" ? NSNull() as Any : m.id], all: all)
                      }
                      .accessibilityIdentifier("timeline.caption.highlightMode.\(m.id)")
                    }
                  }
                }
              }
            }
            let actNow = (app["activeColor"] as? String) ?? colors.first(where: { $0.key == "activeColor" })?.value ?? "#FFD60A"
            TextColorRow(current: actNow, eyedrop: { eyedrop { model.lookCaptions(keys, change: ["activeColor": $0], all: all) } },
                         pick: { model.lookCaptions(keys, change: ["activeColor": $0], all: all) }, idPrefix: "timeline.captionColor.activeColor.")
            sizeSlider(shown: shown)
          case "Stroke":
            let curPreset = (app["stroke"] as? String) ?? settings["stroke"] as? String ?? "none"
            let curSW = (lookDrag?.key == "strokeWidth" ? lookDrag?.value : nil)
              ?? appNum("strokeWidth")
              ?? (curPreset == "thin" ? 4 : curPreset == "medium" ? 8 : curPreset == "large" ? 13 : 0)
            let outlineCol = (app["outlineColor"] as? String) ?? colors.first { $0.key == "outlineColor" }?.value ?? "#000000"
            if controls.contains("stroke") {
              chips("Preset", key: "stroke", options: ["none", "thin", "medium", "large"],
                    now: (appNum("strokeWidth") == 0 ? "none" : curPreset)) { chosen in
                model.lookCaptions(keys, change: ["stroke": chosen, "strokeWidth": NSNull()], all: all)
              }
            }
            if controls.contains("strokeWidth") {
              lookSlider("Width", key: "strokeWidth", value: curSW, range: 0...24, format: { "\(Int($0.rounded()))" },
                         extraOnCommit: ["stroke": NSNull()], roundTo: 1)
            }
            if curSW > 0 || (app["strokeWidth"] == nil && curPreset != "none") {
              TextColorRow(current: outlineCol, eyedrop: { eyedrop { model.lookCaptions(keys, change: ["outlineColor": $0], all: all) } },
                           pick: { model.lookCaptions(keys, change: ["outlineColor": $0], all: all) }, idPrefix: "timeline.captionColor.outlineColor.")
            }
          case "Background":
            let styleBg = colors.first { $0.key == "backgroundColor" }?.value
            let curBg = (app["backgroundColor"] as? String) ?? styleBg
            let bgOff = curBg == nil || curBg?.trimmingCharacters(in: .whitespaces).lowercased() == "transparent" || appNum("backgroundOpacity") == 0
            HStack(spacing: 8) {
              Text("Pill").font(.caption).foregroundStyle(VA.dim).frame(width: 64, alignment: .leading)
              pillChoice("Off", active: bgOff) {
                model.lookCaptions(keys, change: ["backgroundColor": "transparent", "backgroundOpacity": 0], all: all)
              }
              pillChoice("On", active: !bgOff) {
                var patch: [String: Any] = [:]
                if let styleBg {
                  patch = TimelineCut.captionBackgroundOn(everyCaption: all, styleColor: styleBg)
                  patch["backgroundOpacity"] = NSNull()
                } else {
                  patch["backgroundColor"] = "#000000"
                  patch["backgroundOpacity"] = 0.72
                }
                model.lookCaptions(keys, change: patch, all: all)
              }
            }
            if !bgOff {
              TextColorRow(current: curBg ?? "#000000", eyedrop: { eyedrop { model.lookCaptions(keys, change: ["backgroundColor": $0], all: all) } },
                           pick: { model.lookCaptions(keys, change: ["backgroundColor": $0], all: all) }, idPrefix: "timeline.captionColor.backgroundColor.")
              let curOp = (lookDrag?.key == "backgroundOpacity" ? lookDrag?.value : nil) ?? appNum("backgroundOpacity") ?? 0.72
              lookSlider("Opacity", key: "backgroundOpacity", value: curOp, range: 0...1, format: { "\(Int(($0 * 100).rounded()))%" }, roundTo: 2)
              let curRad = (lookDrag?.key == "backgroundRadius" ? lookDrag?.value : nil) ?? appNum("backgroundRadius") ?? 0.28
              lookSlider("Corners", key: "backgroundRadius", value: curRad, range: 0...1, format: { "\(Int(($0 * 100).rounded()))" }, roundTo: 2)
              let curPX = (lookDrag?.key == "backgroundPadX" ? lookDrag?.value : nil) ?? appNum("backgroundPadX") ?? 0.34
              lookSlider("Pad X", key: "backgroundPadX", value: curPX, range: 0...1, format: { "\(Int(($0 * 100).rounded()))" }, roundTo: 2)
              let curPY = (lookDrag?.key == "backgroundPadY" ? lookDrag?.value : nil) ?? appNum("backgroundPadY") ?? 0.14
              lookSlider("Pad Y", key: "backgroundPadY", value: curPY, range: 0...0.6, format: { "\(Int(($0 * 100).rounded()))" }, roundTo: 2)
              let blurOn = appBool("backgroundBlur", default: false)
              Toggle(isOn: Binding(get: { blurOn }, set: { v in
                model.lookCaptions(keys, change: ["backgroundBlur": v], all: all)
              })) { Text("Frosted glass").font(.caption).foregroundStyle(VA.text) }
              .tint(VA.gold)
            }
          case "Shadow":
            let curSh = (app["shadow"] as? String) ?? settings["shadow"] as? String ?? "none"
            let curShOp = (lookDrag?.key == "shadowOpacity" ? lookDrag?.value : nil) ?? appNum("shadowOpacity") ?? (curSh == "none" ? 0 : 0.6)
            let shOn = curShOp > 0 || (app["shadowOpacity"] == nil && curSh != "none")
            if controls.contains("shadow") {
              chips("Preset", key: "shadow", options: ["none", "small", "medium", "large"],
                    now: (appNum("shadowOpacity") == 0 ? "none" : curSh)) { chosen in
                model.lookCaptions(keys, change: ["shadow": chosen, "shadowOpacity": NSNull(), "shadowBlur": NSNull(), "shadowDistance": NSNull(), "shadowAngle": NSNull()], all: all)
              }
            }
            if controls.contains("shadowParams") {
              lookSlider("Opacity", key: "shadowOpacity", value: curShOp, range: 0...1, format: { "\(Int(($0 * 100).rounded()))%" }, roundTo: 2)
            }
            if shOn {
              let shCol = (app["shadowColor"] as? String) ?? settings["shadowColor"] as? String ?? "rgba(0,0,0,0.6)"
              TextColorRow(current: shCol, eyedrop: { eyedrop { model.lookCaptions(keys, change: ["shadowColor": $0], all: all) } },
                           pick: { model.lookCaptions(keys, change: ["shadowColor": $0], all: all) }, idPrefix: "timeline.captionColor.shadowColor.")
              if controls.contains("shadowParams") {
                let curBlur = (lookDrag?.key == "shadowBlur" ? lookDrag?.value : nil) ?? appNum("shadowBlur") ?? 0.12
                lookSlider("Blur", key: "shadowBlur", value: curBlur, range: 0...0.6, format: { "\(Int(($0 * 100).rounded()))" }, roundTo: 3)
                let curDist = (lookDrag?.key == "shadowDistance" ? lookDrag?.value : nil) ?? appNum("shadowDistance") ?? 0.05
                lookSlider("Distance", key: "shadowDistance", value: curDist, range: 0...0.3, format: { "\(Int(($0 * 100).rounded()))" }, roundTo: 3)
                let curAng = (lookDrag?.key == "shadowAngle" ? lookDrag?.value : nil) ?? appNum("shadowAngle") ?? 90
                lookSlider("Angle", key: "shadowAngle", value: curAng, range: -180...180, format: { "\(Int($0.rounded()))°" }, roundTo: 0)
              }
            }
          case "Format":
            formatControls(line, controls: controls, settings: settings, app: app, appNum: appNum, appBool: appBool, shownSize: shown)
          default:
            sizeSlider(shown: shown)
          }
        }
      }
      .padding(.horizontal, 16).padding(.vertical, 6)
    }
  }

  @ViewBuilder
  private func formatControls(_ line: TimelineCaption?, controls: [String], settings: [String: Any], app: [String: Any],
                              appNum: (String) -> Double?, appBool: (String, Bool) -> Bool, shownSize: Double) -> some View {
    sizeSlider(shown: shownSize)
    if controls.contains("align") {
      let curAlign = (app["align"] as? String) ?? (settings["align"] as? String) ?? "center"
      HStack(spacing: 8) {
        Text("Align").font(.caption).foregroundStyle(VA.dim).frame(width: 64, alignment: .leading)
        ForEach([("left", "text.alignleft", "Left"), ("center", "text.aligncenter", "Center"), ("right", "text.alignright", "Right")], id: \.0) { id, ic, lbl in
          Button { model.lookCaptions(keys, change: ["align": id], all: all) } label: {
            Image(systemName: ic).font(.caption.weight(.semibold))
              .foregroundStyle(curAlign == id ? .black : VA.text)
              .frame(width: 36, height: 28)
              .background(curAlign == id ? VA.text : VA.bg, in: Capsule())
          }
          .buttonStyle(.plain)
          .accessibilityLabel(lbl)
          .accessibilityIdentifier("timeline.caption.align.\(id)")
        }
      }
    }
    if controls.contains("case") {
      let curCase = (app["case"] as? String) ?? (settings["case"] as? String) ?? "normal"
      HStack(spacing: 8) {
        Text("Case").font(.caption).foregroundStyle(VA.dim).frame(width: 64, alignment: .leading)
        ForEach([("normal", "Aa"), ("upper", "AA"), ("lower", "aa")], id: \.0) { id, lbl in
          pillChoice(lbl, active: curCase == id) { model.lookCaptions(keys, change: ["case": id], all: all) }
        }
      }
    }
    if controls.contains("lineBreak") {
      let multi = appBool("lineBreak", true)
      HStack(spacing: 8) {
        Text("Lines").font(.caption).foregroundStyle(VA.dim).frame(width: 64, alignment: .leading)
        pillChoice("Monoline", active: !multi) { model.lookCaptions(keys, change: ["lineBreak": false], all: all) }
        pillChoice("Multiline", active: multi) { model.lookCaptions(keys, change: ["lineBreak": true], all: all) }
      }
    }
    if controls.contains("words") {
      let curW = (app["words"] as? NSNumber)?.intValue ?? (settings["words"] as? NSNumber)?.intValue ?? 0
      HStack(spacing: 8) {
        Text("Words").font(.caption).foregroundStyle(VA.dim).frame(width: 64, alignment: .leading)
        Text(curW > 0 ? "\(curW)" : "Auto").font(.caption.monospacedDigit()).foregroundStyle(VA.text).frame(width: 36, alignment: .leading)
        Stepper("", value: Binding(get: { curW }, set: { v in
          model.lookCaptions(keys, change: ["words": v < 1 ? NSNull() as Any : min(12, v)], all: all)
        }), in: 0...12).labelsHidden()
      }
    }
    if controls.contains("letterSpacing") {
      let curLS = (lookDrag?.key == "letterSpacing" ? lookDrag?.value : nil) ?? appNum("letterSpacing") ?? 0
      lookSlider("Spacing", key: "letterSpacing", value: curLS, range: -0.15...0.5, format: { String(format: "%+.2f", $0) }, roundTo: 3)
    }
    if controls.contains("lineHeight") {
      let curLH = (lookDrag?.key == "lineHeight" ? lookDrag?.value : nil) ?? appNum("lineHeight") ?? 1.15
      lookSlider("Line gap", key: "lineHeight", value: curLH, range: 0.8...2.2, format: { String(format: "%.2f", $0) }, roundTo: 2)
    }
    // Rotation & Opacity (live via CaptionAnimations + keyframes)
    let pose = line.map { model.cut.captionPlaced(line: $0, at: model.time) }
    let hasKeyframes = line.map { !model.cut.captionKeyframeTimes(line: $0).isEmpty } ?? false
    let baseRot = (all && !hasKeyframes) ? (model.cut.captionEdits.rotation ?? 0) : (pose?.rotate ?? 0)
    let curRot = rotationDrag ?? baseRot
    HStack(spacing: 8) {
      Text("Rotate").font(.caption).foregroundStyle(VA.dim).frame(width: 64, alignment: .leading)
      Slider(value: Binding(get: { min(180, max(-180, curRot)) }, set: { v in
        let r = v.rounded()
        rotationDrag = r
        model.rotateCaptions(keys, r, all: all, editing: true)
      }), in: -180...180) { editing in
        if !editing, let r = rotationDrag {
          rotationDrag = nil
          model.rotateCaptions(keys, r, all: all, editing: false)
        }
      }
      .tint(VA.text)
      .accessibilityIdentifier("timeline.captionRotation")
      Button {
        rotationDrag = nil
        model.rotateCaptions(keys, 0, all: all, editing: false)
      } label: {
        Text("\(Int(curRot.rounded()))°").font(.caption.monospacedDigit()).foregroundStyle(abs(curRot) >= 0.5 ? VA.gold : VA.text).frame(width: 38, alignment: .trailing)
      }
      .buttonStyle(.plain)
    }
    let baseOp = (all && !hasKeyframes) ? (model.cut.captionEdits.opacity ?? 1) : (pose?.opacity ?? 1)
    let curOp = opacityDrag ?? baseOp
    HStack(spacing: 8) {
      Text("Opacity").font(.caption).foregroundStyle(VA.dim).frame(width: 64, alignment: .leading)
      Slider(value: Binding(get: { curOp * 100 }, set: { v in
        let op = (v / 100 * 100).rounded() / 100
        opacityDrag = op
        model.setCaptionOpacity(keys, op, all: all, editing: true)
      }), in: 0...100) { editing in
        if !editing, let op = opacityDrag {
          opacityDrag = nil
          model.setCaptionOpacity(keys, op, all: all, editing: false)
        }
      }
      .tint(VA.text)
      .accessibilityIdentifier("timeline.captionOpacity")
      Text("\(Int((curOp * 100).rounded()))%").font(.caption.monospacedDigit()).foregroundStyle(VA.text).frame(width: 38, alignment: .trailing)
    }
    if controls.contains("textEffects") {
      let ulOn = appBool("underline", false)
      Toggle(isOn: Binding(get: { ulOn }, set: { v in
        model.lookCaptions(keys, change: ["underline": v], all: all)
      })) { Text("Underline").font(.caption).foregroundStyle(VA.text) }
      .tint(VA.gold)
    }
    if controls.contains("punctuation") {
      let punctOn = appBool("punctuation", false)
      Toggle(isOn: Binding(get: { punctOn }, set: { v in
        model.lookCaptions(keys, change: ["punctuation": v], all: all)
      })) { Text("Punctuation").font(.caption).foregroundStyle(VA.text) }
      .tint(VA.gold)
    }
    if controls.contains("silences") {
      let silencesOn = appBool("silences", false)
      Toggle(isOn: Binding(get: { silencesOn }, set: { v in
        model.lookCaptions(keys, change: ["silences": v], all: all)
      })) { Text("Stay up through pauses").font(.caption).foregroundStyle(VA.text) }
      .tint(VA.gold)
    }
  }

  private func sizeSlider(shown: Double) -> some View {
    HStack(spacing: 8) {
      Text("Size").font(.caption).foregroundStyle(VA.dim).frame(width: 64, alignment: .leading)
      Slider(value: Binding(get: { size ?? shown }, set: { size = $0; model.lookCaptions(keys, size: $0, all: all, editing: true) }), in: 16...240) { editing in
        if !editing, let v = size { model.lookCaptions(keys, size: v, all: all); size = nil }
      }
      .tint(VA.text)
      .accessibilityIdentifier("timeline.captionSize")
      Text("\(Int((size ?? shown).rounded()))").font(.caption.monospacedDigit()).foregroundStyle(VA.text).frame(width: 38, alignment: .trailing)
    }
  }

  private func lookSlider(_ label: String, key: String, value: Double, range: ClosedRange<Double>,
                          format: (Double) -> String, extraOnCommit: [String: Any] = [:], roundTo places: Int) -> some View {
    let factor = Foundation.pow(10.0, Double(places))
    return HStack(spacing: 8) {
      Text(label).font(.caption).foregroundStyle(VA.dim).frame(width: 64, alignment: .leading)
      Slider(value: Binding(
        get: { min(range.upperBound, max(range.lowerBound, value)) },
        set: { raw in
          let v = (raw * factor).rounded() / factor
          lookDrag = (key, v)
          var ch = extraOnCommit
          ch[key] = v
          model.lookCaptions(keys, change: ch, all: all, editing: true)
        }
      ), in: range) { editing in
        if !editing, let d = lookDrag, d.key == key {
          lookDrag = nil
          var ch = extraOnCommit
          ch[key] = d.value
          model.lookCaptions(keys, change: ch, all: all)
        }
      }
      .tint(VA.text)
      .accessibilityIdentifier("timeline.caption.\(key)")
      Text(format(value)).font(.caption.monospacedDigit()).foregroundStyle(VA.text).frame(width: 38, alignment: .trailing)
    }
  }

  private func pillChoice(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title).font(.caption.weight(.medium)).foregroundStyle(active ? .black : VA.text)
        .padding(.horizontal, 10).frame(height: 28)
        .background(active ? VA.text : VA.bg, in: Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(active ? .isSelected : [])
  }

  /// Styles' parts: the colour each changes and the setting for its width.
  static let parts: [(name: String, color: String?, width: String?)] = [
    ("Text", "textColor", nil), ("Highlight", "activeColor", nil), ("Stroke", "outlineColor", "stroke"),
    ("Background", "backgroundColor", nil), ("Shadow", "shadowColor", "shadow"), ("Format", nil, nil),
  ]

  /// Effects tab: Glow / Neon, Gradient fill, 3D depth & Hollow, Frosted glass, plus quick access to Stroke & Shadow.
  private func effects(_ line: TimelineCaption?) -> some View {
    let style = line?.style ?? "", settings = model.captionSettings(style), app = line?.appearance ?? [:]
    let appNum: (String) -> Double? = { k in
      if let d = app[k] as? NSNumber, CFGetTypeID(d) != CFBooleanGetTypeID() { return d.doubleValue }
      if let d = settings[k] as? NSNumber, CFGetTypeID(d) != CFBooleanGetTypeID() { return d.doubleValue }
      return nil
    }
    let appBool: (String, Bool) -> Bool = { k, fallback in
      if let b = app[k] as? Bool { return b }
      if let b = settings[k] as? Bool { return b }
      return fallback
    }
    let subParts = ["Glow", "Gradient", "3D & Hollow"]
    let active = subParts.contains(effectPart) ? effectPart : subParts[0]
    return ScrollView {
      VStack(alignment: .leading, spacing: 12) {
        HStack(spacing: 18) {
          ForEach(subParts, id: \.self) { p in
            Button { effectPart = p } label: {
              Text(p).font(.footnote.weight(.medium)).foregroundStyle(p == active ? VA.text : VA.dim)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(p == active ? .isSelected : [])
            .accessibilityIdentifier("timeline.captionEffectPart.\(p.lowercased().replacingOccurrences(of: " ", with: ""))")
          }
          Spacer()
        }
        switch active {
        case "Glow":
          let curBlur = (lookDrag?.key == "glowBlur" ? lookDrag?.value : nil) ?? appNum("glowBlur") ?? 0
          let curScope = (app["glowScope"] as? String) ?? (settings["glowScope"] as? String) ?? "all"
          let curCol = (app["glowColor"] as? String) ?? (settings["glowColor"] as? String) ?? "#FFD60A"
          lookSlider("Glow", key: "glowBlur", value: curBlur, range: 0...0.8, format: { $0 > 0 ? "\(Int(($0 * 100).rounded()))" : "Off" }, roundTo: 3)
          if curBlur > 0 {
            HStack(spacing: 8) {
              Text("Scope").font(.caption).foregroundStyle(VA.dim).frame(width: 64, alignment: .leading)
              pillChoice("All words", active: curScope == "all") {
                model.lookCaptions(keys, change: ["glowScope": "all"], all: all)
              }
              pillChoice("Active word", active: curScope == "active") {
                model.lookCaptions(keys, change: ["glowScope": "active"], all: all)
              }
            }
            TextColorRow(current: curCol, eyedrop: { eyedrop { model.lookCaptions(keys, change: ["glowColor": $0], all: all) } },
                         pick: { model.lookCaptions(keys, change: ["glowColor": $0], all: all) }, idPrefix: "timeline.captionColor.glowColor.")
          }
        case "Gradient":
          let curGrad = (app["textGradient"] as? [String]) ?? (settings["textGradient"] as? [String]) ?? []
          let curAng = (lookDrag?.key == "textGradientAngle" ? lookDrag?.value : nil) ?? appNum("textGradientAngle") ?? 180
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
              ForEach(Self.gradientPresets, id: \.id) { g in
                let on = (g.colors.isEmpty && curGrad.isEmpty) || (!g.colors.isEmpty && curGrad == g.colors)
                Button {
                  if g.colors.isEmpty {
                    model.lookCaptions(keys, change: ["textGradient": [String](), "textGradientAngle": NSNull()], all: all)
                  } else {
                    model.lookCaptions(keys, change: ["textGradient": g.colors, "textGradientAngle": curAng], all: all)
                  }
                } label: {
                  VStack(spacing: 3) {
                    if g.colors.isEmpty {
                      Image(systemName: "circle.slash").font(.system(size: 16)).foregroundStyle(VA.dim)
                        .frame(width: 44, height: 30).background(VA.bg, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? VA.text : VA.line, lineWidth: on ? 2 : 1))
                    } else {
                      LinearGradient(colors: g.colors.compactMap { Color(css: $0) }, startPoint: .leading, endPoint: .trailing)
                        .frame(width: 44, height: 30).clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? VA.text : .clear, lineWidth: 2))
                    }
                    Text(g.name).font(.system(size: 10)).foregroundStyle(on ? VA.text : VA.dim)
                  }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("timeline.captionGradient.\(g.id)")
              }
            }
          }
          if curGrad.count >= 2 {
            VStack(alignment: .leading, spacing: 6) {
              Text("Start").font(.caption).foregroundStyle(VA.dim)
              TextColorRow(current: curGrad[0], eyedrop: { eyedrop { c in var n = curGrad; n[0] = c; model.lookCaptions(keys, change: ["textGradient": n], all: all) } },
                           pick: { c in var n = curGrad; n[0] = c; model.lookCaptions(keys, change: ["textGradient": n], all: all) }, idPrefix: "timeline.captionColor.grad0.")
              Text("End").font(.caption).foregroundStyle(VA.dim)
              TextColorRow(current: curGrad[1], eyedrop: { eyedrop { c in var n = curGrad; n[1] = c; model.lookCaptions(keys, change: ["textGradient": n], all: all) } },
                           pick: { c in var n = curGrad; n[1] = c; model.lookCaptions(keys, change: ["textGradient": n], all: all) }, idPrefix: "timeline.captionColor.grad1.")
            }
            lookSlider("Angle", key: "textGradientAngle", value: curAng, range: 0...360, format: { "\(Int($0.rounded()))°" }, roundTo: 0)
          }
        default:
          let hollowOn = appBool("hollow", false)
          Toggle(isOn: Binding(get: { hollowOn }, set: { v in
            model.lookCaptions(keys, change: ["hollow": v], all: all)
          })) { Text("Hollow outline").font(.caption).foregroundStyle(VA.text) }
          .tint(VA.gold)
          .accessibilityIdentifier("timeline.caption.hollow")
          let ulOn = appBool("underline", false)
          Toggle(isOn: Binding(get: { ulOn }, set: { v in
            model.lookCaptions(keys, change: ["underline": v], all: all)
          })) { Text("Underline").font(.caption).foregroundStyle(VA.text) }
          .tint(VA.gold)
          .accessibilityIdentifier("timeline.caption.underline")
          let blurOn = appBool("backgroundBlur", false)
          Toggle(isOn: Binding(get: { blurOn }, set: { v in
            model.lookCaptions(keys, change: ["backgroundBlur": v], all: all)
          })) { Text("Frosted glass pill").font(.caption).foregroundStyle(VA.text) }
          .tint(VA.gold)
          .accessibilityIdentifier("timeline.caption.backgroundBlur")
          let extOn = appBool("extrude", false)
          Toggle(isOn: Binding(get: { extOn }, set: { v in
            model.lookCaptions(keys, change: ["extrude": v], all: all)
          })) { Text("3D depth").font(.caption).foregroundStyle(VA.text) }
          .tint(VA.gold)
          .accessibilityIdentifier("timeline.caption.extrude")
          if extOn {
            let extCol = (app["extrudeColor"] as? String) ?? (settings["extrudeColor"] as? String) ?? "#000000"
            TextColorRow(current: extCol, eyedrop: { eyedrop { model.lookCaptions(keys, change: ["extrudeColor": $0], all: all) } },
                         pick: { model.lookCaptions(keys, change: ["extrudeColor": $0], all: all) }, idPrefix: "timeline.captionColor.extrudeColor.")
          }
        }
      }
      .padding(.horizontal, 16).padding(.vertical, 6)
    }
  }

  /// Accent tab: per-word manual/auto Accent styling (Words), plus style Keywords (1–3 cycling accent colors) and Auto Emojis.
  private func accent(_ line: TimelineCaption?) -> some View {
    let style = line?.style ?? "", controls = model.captionControls(style), settings = model.captionSettings(style), app = line?.appearance ?? [:]
    let appBool: (String, Bool) -> Bool = { k, fallback in
      if let b = app[k] as? Bool { return b }
      if let b = settings[k] as? Bool { return b }
      return fallback
    }
    var subParts = ["Words"]
    if controls.contains("keywords") { subParts.append("Keywords") }
    if controls.contains("emoji") { subParts.append("Emojis") }
    let active = subParts.contains(accentPart) ? accentPart : "Words"
    return VStack(spacing: 0) {
      HStack(spacing: 18) {
        ForEach(subParts, id: \.self) { p in
          Button { accentPart = p } label: {
            Text(p).font(.footnote.weight(.medium)).foregroundStyle(p == active ? VA.text : VA.dim)
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(p == active ? .isSelected : [])
          .accessibilityIdentifier("timeline.captionAccentPart.\(p.lowercased())")
        }
        Spacer()
      }
      .padding(.horizontal, 16).padding(.vertical, 6)
      switch active {
      case "Words":
        CaptionHighlightPanel(model: model, close: done, embedded: true)
      case "Keywords":
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            let kwOn = appBool("keywords", false)
            Toggle(isOn: Binding(get: { kwOn }, set: { v in
              model.lookCaptions(keys, change: ["keywords": v], all: all)
            })) { Text("Highlight keywords automatically").font(.caption).foregroundStyle(VA.text) }
            .tint(VA.gold)
            .accessibilityIdentifier("timeline.caption.keywords")
            if kwOn {
              let palette = CaptionEditor.keywordPalette
              let kwColors = (app["keywordColors"] as? [String]) ?? (settings["keywordColors"] as? [String]) ?? [palette[0]]
              HStack(spacing: 8) {
                Text("Colors").font(.caption).foregroundStyle(VA.dim).frame(width: 64, alignment: .leading)
                ForEach([1, 2, 3], id: \.self) { count in
                  pillChoice("\(count)", active: kwColors.count == count) {
                    let next = Array((kwColors + palette.dropFirst(kwColors.count)).prefix(count))
                    model.lookCaptions(keys, change: ["keywordColors": next], all: all)
                  }
                }
              }
              ForEach(Array(kwColors.enumerated()), id: \.offset) { idx, col in
                let lbl = ["Main", "Second", "Third"][min(idx, 2)]
                VStack(alignment: .leading, spacing: 4) {
                  Text(lbl).font(.caption).foregroundStyle(VA.dim)
                  TextColorRow(current: col, eyedrop: { eyedrop { c in var n = kwColors; n[idx] = c; model.lookCaptions(keys, change: ["keywordColors": n], all: all) } },
                               pick: { c in var n = kwColors; n[idx] = c; model.lookCaptions(keys, change: ["keywordColors": n], all: all) }, idPrefix: "timeline.captionColor.kw\(idx).")
                }
              }
              let kwBg = (app["keywordBackground"] as? String) ?? (settings["keywordBackground"] as? String) ?? "transparent"
              let bgOn = kwBg != "transparent"
              Toggle(isOn: Binding(get: { bgOn }, set: { on in
                model.lookCaptions(keys, change: ["keywordBackground": on ? "#000000" : "transparent"], all: all)
              })) { Text("Box behind keyword").font(.caption).foregroundStyle(VA.text) }
              .tint(VA.gold)
              if bgOn {
                TextColorRow(current: kwBg, eyedrop: { eyedrop { model.lookCaptions(keys, change: ["keywordBackground": $0], all: all) } },
                             pick: { model.lookCaptions(keys, change: ["keywordBackground": $0], all: all) }, idPrefix: "timeline.captionColor.kwBg.")
              }
              let kwGlow = appBool("keywordShadow", false)
              Toggle(isOn: Binding(get: { kwGlow }, set: { v in
                model.lookCaptions(keys, change: ["keywordShadow": v], all: all)
              })) { Text("Keyword glow").font(.caption).foregroundStyle(VA.text) }
              .tint(VA.gold)
              let kwAnim = (app["keywordAnimation"] as? String) ?? (settings["keywordAnimation"] as? String) ?? "none"
              chips("Motion", key: "keywordAnimation", options: ["none", "pop", "zoom", "punch", "wiggle", "fade"], now: kwAnim)
            }
          }
          .padding(.horizontal, 16).padding(.vertical, 6)
        }
      default:
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            let emoOn = appBool("emoji", false)
            Toggle(isOn: Binding(get: { emoOn }, set: { v in
              model.lookCaptions(keys, change: ["emoji": v], all: all)
            })) { Text("Auto emojis on keywords").font(.caption).foregroundStyle(VA.text) }
            .tint(VA.gold)
            .accessibilityIdentifier("timeline.caption.emoji")
            if emoOn {
              let pos = (app["emojiPosition"] as? String) ?? (settings["emojiPosition"] as? String) ?? "word"
              HStack(spacing: 8) {
                Text("Place").font(.caption).foregroundStyle(VA.dim).frame(width: 64, alignment: .leading)
                pillChoice("On word", active: pos == "word") { model.lookCaptions(keys, change: ["emojiPosition": "word"], all: all) }
                pillChoice("Above", active: pos == "top") { model.lookCaptions(keys, change: ["emojiPosition": "top"], all: all) }
              }
              let anim = (app["emojiAnimation"] as? String) ?? (settings["emojiAnimation"] as? String) ?? "pop"
              chips("Motion", key: "emojiAnimation", options: ["none", "pop", "spin", "bounce"], now: anim)
            }
          }
          .padding(.horizontal, 16).padding(.vertical, 6)
        }
      }
    }
  }

  /// Every caption animation we draw is one tile (CaptionAnimations.captionList): the typing family as tiles of their
  /// own (Typewriter, Type 1, Type 2, Type & Erase, Relentless Typing), Single Line, the Ins, the Outs and the Loops. A
  /// caption has one: picking a tile takes the others off, in one undo step, and plays the caption. Under the grid, one
  /// slider: how long it lasts (an In or Out), how fast it types or loops. Then, when the caption's style has them, the
  /// style's own moves for the caption and each word.
  private func animations(_ line: TimelineCaption?) -> some View {
    let style = line?.style ?? "", controls = model.captionControls(style), settings = model.captionSettings(style)
    let kinds = [("Caption look", "captionAnimation"), ("Each word", "wordAnimation")].filter { controls.contains($0.1) }
    let c = model.cut.captionEdits
    let eff = all ? (enter: c.enter, exit: c.exit, loop: c.loop) : c.effectiveMotion(for: line?.key ?? keys.first)
    let picked = CaptionAnimations.captionTile(enter: eff.enter, exit: eff.exit, loop: eff.loop)
    let favourites = KeptList(stored: captionAnimFavourites)
    let q = animQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let list = CaptionAnimations.captionList.filter { t in
      (!animFavouritesOnly || favourites.contains(t.id)) && (q.isEmpty || t.name.lowercased().contains(q) || t.kind.contains(q))
    }
    let playing = line?.key
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 14) {
        if animSearching {
          HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(VA.dim)
            TextField("Search", text: $animQuery).font(.footnote).foregroundStyle(VA.text)
              .textInputAutocapitalization(.never).autocorrectionDisabled()
              .accessibilityIdentifier("timeline.captionAnimSearch")
          }
          .padding(.horizontal, 10).frame(height: 32)
          .background(VA.bg, in: RoundedRectangle(cornerRadius: 8))
          Button("Cancel") { animSearching = false; animQuery = "" }.font(.footnote).foregroundStyle(VA.text)
            .accessibilityIdentifier("timeline.captionAnimSearchCancel")
        } else {
          Button { animSearching = true; animFavouritesOnly = false } label: {
            Image(systemName: "magnifyingglass").font(.system(size: 14)).foregroundStyle(VA.text)
              .frame(width: 32, height: 32).background(VA.bg, in: Circle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Search animations")
          .accessibilityIdentifier("timeline.captionAnimSearchOpen")
          Rectangle().fill(VA.line).frame(width: 1, height: 16)
          Button { animFavouritesOnly.toggle() } label: {
            Image(systemName: animFavouritesOnly ? "bookmark.fill" : "bookmark").font(.system(size: 15))
              .foregroundStyle(animFavouritesOnly ? VA.text : VA.dim).frame(width: 28, height: 32)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Favourites")
          .accessibilityAddTraits(animFavouritesOnly ? .isSelected : [])
          .accessibilityIdentifier("timeline.captionAnimFavourites")
          Button { animFavouritesOnly = false } label: {
            Text("Caption").font(.subheadline.weight(.semibold)).foregroundStyle(animFavouritesOnly ? VA.dim : VA.text)
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(animFavouritesOnly ? [] : .isSelected)
          .accessibilityIdentifier("timeline.captionAnimKind.caption")
          Spacer(minLength: 0)
        }
      }
      .padding(.horizontal, 16)
      ScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
          if q.isEmpty && !animFavouritesOnly {
            Button { model.animateCaptions(.enter, nil, keys: keys, all: all, playing: playing, alone: true) } label: {
              motionTile(on: picked == nil, name: "None") { Image(systemName: "circle.slash").font(.system(size: 20)).foregroundStyle(VA.dim) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("None")
            .accessibilityAddTraits(picked == nil ? .isSelected : [])
            .accessibilityIdentifier("timeline.captionAnim.none")
          }
          ForEach(Array(list.enumerated()), id: \.element.id) { n, t in
            let on = picked == t.id
            let slot = Self.pageSlot(t.slot)
            Button {
              let was = slot == .enter ? eff.enter : slot == .exit ? eff.exit : eff.loop
              let motion: EditDocument.TextMotion
              switch t.slot {
              case .loop: motion = .init(kind: t.kind, speed: was?.speed ?? 1)
              case .enter where CaptionAnimations.isTyping(t.kind):
                motion = .init(kind: t.kind, speed: CaptionAnimations.isTyping(was?.kind) ? was?.speed : nil)
              case .enter where t.kind == CaptionAnimations.singleLine: motion = .init(kind: t.kind)
              default: motion = .init(kind: t.kind, dur: was?.dur ?? TextAnimations.defaultDuration)
              }
              model.animateCaptions(slot, motion, keys: keys, all: all, playing: playing, alone: true)
            } label: {
              // (the typing family's tiles are the type-on's: letters one by one; Single Line's a pop, a word at a time;
              // an Out's tile plays as it goes out)
              motionTile(on: on, name: t.name, kept: favourites.contains(t.id)) {
                TextAnimationLoop(kind: CaptionAnimations.isTyping(t.kind) ? "type" : t.kind == CaptionAnimations.singleLine ? "pop" : t.kind,
                                  slot: slot, phase: Double(n) * 0.11)
              }
            }
            .buttonStyle(.plain)
            .contextMenu {
              Button {
                var f = favourites; f.toggle(t.id); captionAnimFavourites = f.stored
              } label: {
                favourites.contains(t.id) ? Label("Remove from Favourites", systemImage: "bookmark.slash") : Label("Add to Favourites", systemImage: "bookmark")
              }
            }
            .accessibilityLabel(t.name)
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityIdentifier("timeline.captionAnim.\(t.id)")
          }
        }
        .padding(.horizontal, 12)
        if list.isEmpty {
          Text(animFavouritesOnly ? "Press and hold an animation to add it to Favourites." : "No animations found")
            .font(.footnote).foregroundStyle(VA.dim).frame(maxWidth: .infinity).padding(.vertical, 24)
        }
        if !kinds.isEmpty {
          VStack(alignment: .leading, spacing: 8) {
            ForEach(kinds, id: \.1) { k in
              chips(k.0, key: k.1, options: model.captionAnimations, now: (line?.appearance[k.1] as? String) ?? settings[k.1] as? String ?? "none")
            }
          }
          .padding(.horizontal, 16).padding(.top, 12)
        }
      }
      amountSlider(eff: eff, line: line, playing: playing)
    }
  }

  /// The one slider under the caption animations: how long an In or Out lasts, how fast the typing types (not Type
  /// 2's, which follows the words; not Single Line's), or how fast a Loop loops.
  @ViewBuilder
  private func amountSlider(eff: (enter: EditDocument.TextMotion?, exit: EditDocument.TextMotion?, loop: EditDocument.TextMotion?),
                            line: TimelineCaption?, playing: String?) -> some View {
    let tile = CaptionAnimations.captionTile(enter: eff.enter, exit: eff.exit, loop: eff.loop)
    let slot: TextAnimationsPage.Slot? = tile.map { $0.hasPrefix("enter.") ? .enter : $0.hasPrefix("exit.") ? .exit : .loop }
    if let slot, let m = slot == .enter ? eff.enter : slot == .exit ? eff.exit : eff.loop,
       m.kind != CaptionAnimations.singleLine, m.kind != "typing-words" {
      let typing = CaptionAnimations.isTyping(m.kind)
      let byPace = slot == .loop || typing
      let longest = min(TextAnimations.longest, max(0.1, line?.length ?? 1))
      let value = byPace ? (m.speed ?? 1) : min(longest, m.dur ?? TextAnimations.defaultDuration)
      let motion: (Double) -> EditDocument.TextMotion = { v in byPace ? .init(kind: m.kind, speed: v) : .init(kind: m.kind, dur: v) }
      HStack(spacing: 8) {
        Text(byPace ? "Speed" : "Length").font(.caption).foregroundStyle(VA.dim).frame(width: 52, alignment: .leading)
        Slider(value: Binding(get: { value }, set: { v in
          model.animateCaptions(slot, motion(v), keys: keys, all: all, playing: playing, editing: true)
        }), in: byPace ? 0.25...3 : 0.1...max(0.11, longest)) { editing in
          if !editing {
            let c = model.cut.captionEdits
            let now = all ? (enter: c.enter, exit: c.exit, loop: c.loop) : c.effectiveMotion(for: line?.key ?? keys.first)
            model.animateCaptions(slot, slot == .loop ? now.loop : slot == .enter ? now.enter : now.exit, keys: keys, all: all, playing: playing)
          }
        }
        .tint(VA.text)
        .accessibilityIdentifier("timeline.captionAnimAmount")
      }
      .padding(.horizontal, 16).padding(.bottom, 8)
    }
  }

  static func pageSlot(_ s: CaptionAnimations.Slot) -> TextAnimationsPage.Slot {
    switch s { case .enter: .enter; case .exit: .exit; case .loop: .loop }
  }

  private func motionTile(on: Bool, name: String, kept: Bool = false, @ViewBuilder _ face: () -> some View) -> some View {
    VStack(spacing: 4) {
      face()
        .allowsHitTesting(false)
        .frame(height: 46).frame(maxWidth: .infinity)
        .background(VA.bg, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? VA.gold : .clear, lineWidth: 2))
        .overlay(alignment: .topTrailing) {
          if kept { Image(systemName: "bookmark.fill").font(.system(size: 9)).foregroundStyle(VA.text).padding(4) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
      Text(name).font(.system(size: 10)).foregroundStyle(on ? VA.text : VA.dim).lineLimit(1).minimumScaleFactor(0.75)
    }
  }
  static let animationIcon = ["none": "nosign", "fade": "circle.lefthalf.filled", "pop": "burst", "zoom": "plus.magnifyingglass",
    "punch": "bolt", "slide": "arrow.right", "up": "arrow.up", "drop": "arrow.down", "blur": "drop", "wiggle": "water.waves",
    "spin": "arrow.clockwise", "flash": "sun.max"]

  /// A row of choices for one of the look's settings, the one it has outlined.
  private func chips(_ label: String, key: String, options: [String], now: String, pick: ((String) -> Void)? = nil) -> some View {
    HStack(spacing: 8) {
      Text(label).font(.caption).foregroundStyle(VA.dim).frame(width: 64, alignment: .leading)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          ForEach(options, id: \.self) { o in
            Button {
              if let pick { pick(o) } else { model.lookCaptions(keys, change: [key: o], all: all) }
            } label: {
              Text(o == "none" ? "None" : o.prefix(1).uppercased() + o.dropFirst())
                .font(.caption.weight(.medium)).foregroundStyle(now == o ? .black : VA.text)
                .padding(.horizontal, 10).frame(height: 28)
                .background(now == o ? VA.text : VA.bg, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(now == o ? .isSelected : [])
            .accessibilityIdentifier("timeline.caption.\(key).\(o)")
          }
        }
      }
    }
  }

  /// The styles for the filter, each once.
  private var styleList: [CaptionStyle] {
    var seen = Set<String>()
    let catalog = CaptionCatalog.shared
    let q = templateQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    let direct = catalog.groups(for: filter).flatMap(\.1)
    return direct.filter { seen.insert($0.id).inserted }
  }
}
