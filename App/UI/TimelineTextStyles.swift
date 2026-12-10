// Text's Styles tab: one page with a strip of one-tap looks (None first, then about a dozen of our own, each tile just
// "Aa"), the parts of a look (Text, Stroke, Glow, Background, Shadow) with their colours and sliders, and Size and
// Opacity. Each tap is one undo step, each slider one step a drag.
import SwiftUI
import UIKit
import VideoAgentCore

/// A look in the strip.
struct TextStripItem: Identifiable {
  enum Kind { case none, label, outline, shadow, look(Cover.Look) }
  let id: String
  let kind: Kind

  /// None first, then the four a text always had, then ours: outlines, offset shadows, glows and filled boxes.
  static let all: [TextStripItem] = [
    TextStripItem(id: "none", kind: .none), TextStripItem(id: "label", kind: .label), TextStripItem(id: "outline", kind: .outline),
    TextStripItem(id: "shadow", kind: .shadow),
    TextStripItem(id: "ink-outline", kind: .look(Cover.Look(fill: "#ffffff", outline: 0.12, outlineColor: "#000000"))),
    TextStripItem(id: "paper-outline", kind: .look(Cover.Look(fill: "#000000", outline: 0.12, outlineColor: "#ffffff"))),
    TextStripItem(id: "double-outline", kind: .look(Cover.Look(fill: "#ffffff", outline: 0.07, outlineColor: "#000000", outline2: 0.06, outline2Color: "#ffd60a"))),
    TextStripItem(id: "pop", kind: .look(Cover.Look(fill: "#ffd60a", outline: 0.09, outlineColor: "#000000", shadow: [0.06, 0.06, 0], shadowColor: "#000000"))),
    TextStripItem(id: "drop", kind: .look(Cover.Look(fill: "#ffffff", shadow: [0.06, 0.06, 0], shadowColor: "#000000"))),
    TextStripItem(id: "soft", kind: .look(Cover.Look(fill: "#ffffff", shadow: [0, 0.03, 0.22], shadowColor: "#000000cc"))),
    TextStripItem(id: "white-glow", kind: .look(Cover.Look(fill: "#ffffff", glow: 0.35, glowColor: "#ffffff"))),
    TextStripItem(id: "cyan-neon", kind: .look(Cover.Look(fill: "#e8ffff", glow: 0.45, glowColor: "#22d3ee"))),
    TextStripItem(id: "pink-neon", kind: .look(Cover.Look(fill: "#fff0f8", glow: 0.45, glowColor: "#ff2d92"))),
    TextStripItem(id: "white-tag", kind: .look(Cover.Look(fill: "#111111", box: "#ffffff", boxRadius: 0.15, boxPad: [0.3, 0.1]))),
    TextStripItem(id: "black-tag", kind: .look(Cover.Look(fill: "#ffffff", box: "#000000", boxRadius: 0.15, boxPad: [0.3, 0.1]))),
    TextStripItem(id: "yellow-tag", kind: .look(Cover.Look(fill: "#000000", box: "#ffd60a", boxRadius: 0, boxPad: [0.3, 0.1]))),
  ]
}

/// Text's Styles.
struct TextStylesPage: View {
  let model: TimelineEditorModel
  /// The eyedropper: gives the colour picked from the picture to `pick`.
  let eyedrop: (@escaping (String) -> Void) -> Void
  enum Part: String, CaseIterable {
    case text = "Text", stroke = "Stroke", glow = "Glow", background = "Background", shadow = "Shadow"
    case curve = "Curve", spacing = "Spacing", boldItalic = "Bold italic", letterCase = "Case"
    var key: String { self == .boldItalic ? "bolditalic" : self == .letterCase ? "case" : rawValue.lowercased() }
    /// The type's parts, after Shadow: their own controls, no colour row.
    var isType: Bool { [.curve, .spacing, .boldItalic, .letterCase].contains(self) }
  }
  @State private var part = Part.text
  @MainActor private static var tiles: [String: UIImage] = [:]

  static let aligns: [(align: String, name: String, icon: String)] = [
    ("left", "Left", "text.alignleft"), ("center", "Center", "text.aligncenter"), ("right", "Right", "text.alignright"),
  ]

  var body: some View {
    let t = model.panelText
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        if let words = model.wordRange { TextStylingWordsLine(model: model, t: t, words: words) }
        strip(t)
        partTabs(t)
        if part == .glow { glowStyles(t) }
        if !part.isType {
          TextColorRow(current: colour(t), off: part == .text || part == .glow ? nil : { off() }, eyedrop: { eyedrop { pick($0) } }, pick: pick)
        }
        sliders(t)
        typeControls(t)
        if let words = model.wordRange, let t {
          // the selected words' size, as a share of the text's
          let scale = model.cut.wordStyleOf(t, words)?.scale ?? 1
          slider("Size", id: "timeline.textSize", value: t.size * scale, in: 16...300, undo: "Size") { v in
            model.styleLive { c, i in let whole = max(1, c.textShown(i, at: model.time)?.size ?? c.texts[i].size); c.styleWords(i, words) { $0.scale = min(5, max(0.2, v / whole)) } }
          }
        } else {
          // (on a text with keyframes, down to nothing at the playhead: TimelineCut.keyframedTextSizes)
          let sizes = model.panelTextHasKeyframes ? TimelineCut.keyframedTextSizes.lowerBound...TimelineCut.textSliderSizes.upperBound : TimelineCut.textSliderSizes
          slider("Size", id: "timeline.textSize", value: t?.size ?? 70, in: sizes, undo: "Size") { v in model.styleLive { $0.setTextSize($1, v, at: model.time) } }
        }
        slider("Opacity", id: "timeline.textOpacity", value: (t?.opacity ?? 1) * 100, in: 0...100, undo: "Opacity") { v in model.styleLive { $0.setTextOpacity($1, v / 100, at: model.time) } }
        blendRow(t)
        alignRow(t)
      }
      .padding(.vertical, 8)
    }
  }

  // MARK: the strip

  private func blendRow(_ t: TimelineCut.TextItem?) -> some View {
    let activeBlend = t?.blend.flatMap(EditDocument.OverlayBlend.init(rawValue:))
    return ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 6) {
        Text("Blend").font(.system(size: 12, weight: .medium)).foregroundStyle(VA.dim).padding(.trailing, 4)
        blendChip(nil, title: "Normal", on: activeBlend == nil)
        ForEach(EditDocument.OverlayBlend.allCases, id: \.self) { mode in
          blendChip(mode, title: mode.title, on: activeBlend == mode)
        }
      }
      .padding(.horizontal, 12)
    }
  }

  private func alignRow(_ t: TimelineCut.TextItem?) -> some View {
    HStack(spacing: 8) {
      ForEach(Self.aligns, id: \.align) { a in
        let on = (t?.align ?? "center") == a.align
        Button { model.styleText("Align") { $0.setTextAlign($1, a.align) } } label: {
          Image(systemName: a.icon).font(.system(size: 18)).foregroundStyle(on ? VA.gold : VA.text).frame(width: 44, height: 40)
            .background(VA.bg, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(a.name)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("timeline.textAlign." + a.align)
      }
    }
    .padding(.horizontal, 12)
  }

  private func blendChip(_ mode: EditDocument.OverlayBlend?, title: String, on: Bool) -> some View {
    Button { model.styleText("Blend") { $0.setTextBlend($1, mode) } } label: {
      Text(title)
        .font(.system(size: 12, weight: on ? .semibold : .regular))
        .foregroundStyle(on ? VA.gold : VA.text)
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(VA.bg, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? VA.gold : Color.clear, lineWidth: 1))
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Blend \(title)")
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.textBlend.\(mode?.rawValue ?? "none")")
  }

  private func strip(_ t: TimelineCut.TextItem?) -> some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(TextStripItem.all) { item in
          let on = isOn(item, t)
          Button { apply(item) } label: {
            tile(item)
              .frame(width: 52, height: 46)
              .background(VA.bg, in: RoundedRectangle(cornerRadius: 8))
              .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? VA.gold : .clear, lineWidth: 2))
          }
          .buttonStyle(.plain)
          .accessibilityLabel(item.id == "none" ? "None" : "Look: " + item.id.replacingOccurrences(of: "-", with: " "))
          .accessibilityAddTraits(on ? .isSelected : [])
          .accessibilityIdentifier("timeline.textStyle." + item.id)
        }
      }
      .padding(.horizontal, 12)
    }
  }

  private func isOn(_ item: TextStripItem, _ t: TimelineCut.TextItem?) -> Bool {
    guard let t else { return false }
    switch item.kind {
    case .none: return t.look == nil && t.style == Graphics.TextStyle.plain.rawValue
    case .label: return t.look == nil && (t.style == nil || t.style == Graphics.TextStyle.label.rawValue)
    case .outline: return t.look == nil && t.style == Graphics.TextStyle.outline.rawValue
    case .shadow: return t.look == nil && t.style == Graphics.TextStyle.shadow.rawValue
    case .look(let l): return t.look == l
    }
  }

  private func apply(_ item: TextStripItem) {
    model.styleText("Text style") { c, i in
      switch item.kind {
      case .none: c.setTextLook(i, nil); c.setTextStyle(i, .plain)
      case .label: c.setTextLook(i, nil); c.setTextStyle(i, .label)
      case .outline: c.setTextLook(i, nil); c.setTextStyle(i, .outline)
      case .shadow: c.setTextLook(i, nil); c.setTextStyle(i, .shadow)
      case .look(let l): c.setTextLook(i, l)
      }
    }
  }

  @ViewBuilder private func tile(_ item: TextStripItem) -> some View {
    switch item.kind {
    case .none: Text("Aa").font(.system(size: 20, weight: .bold)).foregroundStyle(.white).overlay(Image(systemName: "line.diagonal").foregroundStyle(VA.dim))
    case .label: Self.likeness(.label)
    case .outline: Self.likeness(.outline)
    case .shadow: Self.likeness(.shadow)
    case .look(let l):
      if let img = picture(item.id, l) { Image(uiImage: img).resizable().scaledToFit().padding(4) }
    }
  }

  /// A look's tile: "Aa" drawn in it, kept.
  private func picture(_ id: String, _ look: Cover.Look) -> UIImage? {
    if let img = Self.tiles[id] { return img }
    var l = Cover.Layer(kind: .text, size: 0.16, text: "Aa")
    l.look = look
    guard let made = CoverPainter.text(l, frameWidth: 300) else { return nil }
    let img = UIImage(cgImage: made.image)
    Self.tiles[id] = img
    return img
  }

  /// A small likeness of each of the four plain looks, as the render draws it.
  @ViewBuilder static func likeness(_ s: Graphics.TextStyle) -> some View {
    let aa = Text("Aa").font(.system(size: 20, weight: .bold))
    switch s {
    case .label: aa.foregroundStyle(Color(white: 0.07)).padding(.horizontal, 7).padding(.vertical, 2).background(.white, in: RoundedRectangle(cornerRadius: 6))
    case .plain: aa.foregroundStyle(.white)
    case .outline: aa.foregroundStyle(.white).shadow(color: .black, radius: 0, x: 1.5, y: 1.5).shadow(color: .black, radius: 0, x: -1.5, y: -1.5)
        .shadow(color: .black, radius: 0, x: 1.5, y: -1.5).shadow(color: .black, radius: 0, x: -1.5, y: 1.5)
    case .shadow: aa.foregroundStyle(.white).shadow(color: .black.opacity(0.8), radius: 3, y: 2)
    }
  }

  // MARK: the parts

  private func partTabs(_ t: TimelineCut.TextItem?) -> some View {
    let type = t?.typography, styled = type?.bold == true || type?.italic == true || type?.underline == true
    return ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 18) {
        ForEach(Part.allCases, id: \.self) { p in
          let off = p == .curve && styled               // (Curve greys out while the whole text is bold, italic or underlined)
          Button { part = p } label: {
            Text(p.rawValue).font(.footnote.weight(.medium)).foregroundStyle(part == p ? VA.text : VA.dim.opacity(off ? 0.4 : 1))
          }
          .buttonStyle(.plain)
          .disabled(off)
          .accessibilityAddTraits(part == p ? .isSelected : [])
          .accessibilityIdentifier("timeline.textPart.\(p.key)")
        }
      }
      .padding(.horizontal, 16)
    }
    .onChange(of: styled) { _, s in if s, part == .curve { part = .boldItalic } }
  }

  /// Editing the words selected in the field (Edit style): what changes only them, and a way back to the whole text.

  // MARK: Glow's styles

  /// Glow's styles: None, the rayed one, then the soft one, each tile "Aa" drawn as the glow draws it. A style turns the
  /// glow on when it's off (white, at its usual strength); its colour and strength stay when it changes.
  private func glowStyles(_ t: TimelineCut.TextItem?) -> some View {
    let l = t?.currentLook ?? Cover.Look()
    let on = l.glow != nil, rayed = on && l.glowStyle == Cover.Look.glowRays
    return HStack(spacing: 10) {
      typeTile("None", id: "timeline.textGlowStyle.none", on: !on) { Image(systemName: "nosign").font(.system(size: 18)) } action: { off() }
      ForEach([(Cover.Look.glowRays, "Rays", "rays"), (nil, "Soft", "soft")], id: \.2) { style, name, key in
        typeTile(name, id: "timeline.textGlowStyle.\(key)", on: on && (style == nil ? !rayed : rayed)) {
          if let img = picture("glow-" + key, Cover.Look(fill: "#ffffff", glow: 0.35, glowColor: "#ffffff", glowStyle: style)) {
            Image(uiImage: img).resizable().scaledToFit().padding(3)
          }
        } action: {
          model.styleText("Glow") { $0.changeTextLook($1) { $0.glowStyle = style; $0.glow = $0.glow ?? 0.3; $0.glowColor = $0.glowColor ?? "#ffffff" } }
        }
      }
    }
    .padding(.horizontal, 12)
  }

  // MARK: the type's parts (Curve, Spacing, Bold italic, Case)

  @ViewBuilder private func typeControls(_ t: TimelineCut.TextItem?) -> some View {
    let type = t?.typography ?? EditDocument.Typography()
    switch part {
    case .curve:
      let bend = type.curve ?? 0
      HStack(spacing: 10) {
        typeTile("None", id: "timeline.textCurve.none", on: bend == 0) { Image(systemName: "nosign").font(.system(size: 18)) } action: {
          model.styleText("Curve") { $0.setTypography($1) { $0.curve = nil } }
        }
        typeTile("Arch", id: "timeline.textCurve.arch", on: bend != 0) { Image(systemName: "rainbow").font(.system(size: 18)) } action: {
          if bend == 0 { model.styleText("Curve") { $0.setTypography($1) { $0.curve = 70 } } }
        }
      }
      .padding(.horizontal, 12)
      if bend != 0 {
        slider("Intensity", id: "timeline.textCurveIntensity", value: bend, in: -360...360, undo: "Curve") { v in
          let r = v.rounded()
          model.styleLive { $0.setTypography($1) { $0.curve = r == 0 ? 1 : r } }
        }
      }
    case .spacing:
      slider("Character", id: "timeline.textCharacterSpacing", value: type.spacing ?? 0, in: -10...100, undo: "Spacing") { v in
        let r = v.rounded()
        model.styleLive { $0.setTypography($1) { $0.spacing = r == 0 ? nil : r } }
      }
      slider("Line", id: "timeline.textLineSpacing", value: type.lineSpacing ?? 0, in: -10...100, undo: "Spacing") { v in
        let r = v.rounded()
        model.styleLive { $0.setTypography($1) { $0.lineSpacing = r == 0 ? nil : r } }
      }
    case .boldItalic:
      let words = model.wordRange
      let run = words.flatMap { w in t.flatMap { model.cut.wordStyleOf($0, w) } }
      HStack(spacing: 10) {
        ForEach([("B", "bold", "Bold"), ("I", "italic", "Italic"), ("U", "underline", "Underline")], id: \.1) { mark, key, name in
          let whole = key == "bold" ? type.bold == true : key == "italic" ? type.italic == true : type.underline == true
          let mine = key == "bold" ? run?.bold : key == "italic" ? run?.italic : run?.underline
          let on = words == nil ? whole : (mine ?? whole)
          typeTile(name, id: "timeline.textType.\(key)", on: on) {
            Text(mark).font(.system(size: 20, weight: key == "bold" ? .heavy : .regular)).italic(key == "italic").underline(key == "underline")
          } action: {
            if let words {
              model.styleText(name) { c, i in c.styleWords(i, words) { r in
                switch key { case "bold": r.bold = !on; case "italic": r.italic = !on; default: r.underline = !on }
              } }
            } else {
              model.styleText(name) { c, i in c.setTypography(i) { ty in
                switch key { case "bold": ty.bold = on ? nil : true; case "italic": ty.italic = on ? nil : true; default: ty.underline = on ? nil : true }
              } }
            }
          }
        }
      }
      .padding(.horizontal, 12)
    case .letterCase:
      let words = model.wordRange
      HStack(spacing: 10) {
        ForEach([("TT", "upper", "All capitals"), ("tt", "lower", "All lowercase"), ("Tt", "title", "Capital first letters")], id: \.1) { mark, kind, name in
          typeTile(name, id: "timeline.textCase.\(kind)", on: false) { Text(mark).font(.system(size: 18, weight: .semibold)) } action: {
            model.styleText("Case") { $0.setTextCase($1, kind, range: words) }
            model.retypedFromCase()
          }
        }
      }
      .padding(.horizontal, 12)
    default: EmptyView()
    }
  }

  /// A square tile for one of the type's choices, framed when it's on.
  private func typeTile<L: View>(_ name: String, id: String, on: Bool, @ViewBuilder label: () -> L, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      label().foregroundStyle(VA.text).frame(width: 56, height: 46)
        .background(VA.bg, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? VA.text : .clear, lineWidth: 1.5))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(name)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier(id)
  }

  /// The part's colour now (nil: it's off).
  private func colour(_ t: TimelineCut.TextItem?) -> String? {
    guard let t else { return nil }
    let l = t.currentLook
    if part == .text, let words = model.wordRange, let c = model.cut.wordStyleOf(t, words)?.color { return c }
    switch part {
    case .text: return t.look == nil ? (t.color ?? "#ffffff") : l.fill
    case .curve, .spacing, .boldItalic, .letterCase: return nil
    case .stroke: return l.outline == nil ? nil : l.outlineColor
    case .glow: return l.glow == nil ? nil : l.glowColor
    case .background: return l.box
    case .shadow: return l.shadow == nil ? nil : l.shadowColor.map { String($0.prefix(7)) }
    }
  }

  private func pick(_ hex: String) {
    let t = model.panelText
    if part == .text, let words = model.wordRange {        // the selected words only
      model.styleText("Color") { c, i in c.styleWords(i, words) { $0.color = hex } }
      return
    }
    switch part {
    case .text:
      if t?.look == nil { model.styleText("Color") { $0.setTextColor($1, hex.lowercased() == "#ffffff" ? nil : hex) } }
      else { model.styleText("Color") { $0.changeTextLook($1) { $0.fill = hex } } }
    case .stroke: model.styleText("Stroke") { $0.changeTextLook($1) { $0.outline = $0.outline ?? 0.09; $0.outlineColor = hex } }
    case .glow: model.styleText("Glow") { $0.changeTextLook($1) { $0.glow = $0.glow ?? 0.3; $0.glowColor = hex } }
    // (a plain colour behind each line: an effect's boxes behind each letter, in colours in turn or with a picture, give way to it)
    case .background: model.styleText("Background") { $0.changeTextLook($1) { $0.box = hex; $0.boxRadius = $0.boxRadius ?? 0.2; $0.boxPad = $0.boxPad ?? [0.3, 0.1]; $0.boxEach = nil; $0.boxColors = nil; $0.boxPicture = nil } }
    case .shadow: model.styleText("Shadow") { $0.changeTextLook($1) { $0.shadow = $0.shadow ?? [0, 0.05, 0.12]; $0.shadowColor = hex } }
    case .curve, .spacing, .boldItalic, .letterCase: break
    }
  }

  private func off() {
    switch part {
    case .text, .curve, .spacing, .boldItalic, .letterCase: break
    case .stroke: model.styleText("Stroke") { $0.changeTextLook($1) { $0.outline = nil; $0.outlineColor = nil; $0.outline2 = nil; $0.outline2Color = nil } }
    case .glow: model.styleText("Glow") { $0.changeTextLook($1) { $0.glow = nil; $0.glowColor = nil; $0.glowStyle = nil } }
    case .background: model.styleText("Background") { $0.changeTextLook($1) { $0.box = nil; $0.boxRadius = nil; $0.boxPad = nil; $0.boxEach = nil; $0.boxColors = nil; $0.boxPicture = nil } }
    case .shadow: model.styleText("Shadow") { $0.changeTextLook($1) { $0.shadow = nil; $0.shadowColor = nil } }
    }
  }

  @ViewBuilder private func sliders(_ t: TimelineCut.TextItem?) -> some View {
    let l = t?.currentLook ?? Cover.Look()
    switch part {
    case .text:
      // the letters' fill alone: at 0 they're hollow, the stroke a ring, the glow and shadow kept; on the selected words
      // only when some are picked. ("Fill": the whole text's Opacity is the slider below.)
      if let words = model.wordRange, let t {
        slider("Fill", id: "timeline.textFillOpacity", value: (model.cut.wordStyleOf(t, words)?.fillOpacity ?? 1) * 100, in: 0...100, undo: "Fill") { v in
          model.styleLive { c, i in c.styleWords(i, words) { $0.fillOpacity = v >= 99.5 ? nil : v / 100 } }
        }
      } else {
        slider("Fill", id: "timeline.textFillOpacity", value: (l.fillOpacity ?? 1) * 100, in: 0...100, undo: "Fill") { v in
          model.styleLive { $0.changeTextLook($1) { $0.fillOpacity = v >= 99.5 ? nil : v / 100 } }
        }
      }
    case .curve, .spacing, .boldItalic, .letterCase: EmptyView()
    case .stroke:
      if l.outline != nil {
        slider("Width", id: "timeline.textStroke", value: (l.outline ?? 0) * 100, in: 1...40, undo: "Stroke") { v in model.styleLive { $0.changeTextLook($1) { $0.outline = v / 100 } } }
      }
    case .glow:
      if l.glow != nil {
        slider("Strength", id: "timeline.textGlow", value: (l.glow ?? 0) * 100, in: 5...120, undo: "Glow") { v in model.styleLive { $0.changeTextLook($1) { $0.glow = v / 100 } } }
      }
    case .background:
      if l.box != nil {
        slider("Corners", id: "timeline.textBoxRadius", value: (l.boxRadius ?? 0) * 100, in: 0...100, undo: "Background") { v in model.styleLive { $0.changeTextLook($1) { $0.boxRadius = v / 100 } } }
        slider("Padding", id: "timeline.textBoxPad", value: (l.boxPad?.first ?? 0.3) * 100, in: 0...100, undo: "Background") { v in model.styleLive { $0.changeTextLook($1) { $0.boxPad = [v / 100, v / 300] } } }
      }
    case .shadow:
      if let s = l.shadow, s.count >= 3 {
        slider("Blur", id: "timeline.textShadowBlur", value: s[2] * 100, in: 0...60, undo: "Shadow") { v in model.styleLive { $0.changeTextLook($1) { $0.shadow = [s[0], s[1], v / 100] } } }
        slider("Distance", id: "timeline.textShadowOffset", value: s[1] * 100, in: 0...40, undo: "Shadow") { v in model.styleLive { $0.changeTextLook($1) { $0.shadow = [s[0], v / 100, s[2]] } } }
      }
    }
  }

  /// A named slider: live while it's dragged, one undo step when it's let go.
  private func slider(_ name: String, id: String, value: Double, in range: ClosedRange<Double>, undo: String, _ change: @escaping (Double) -> Void) -> some View {
    HStack(spacing: 8) {
      Text(name).font(.caption).foregroundStyle(VA.dim).frame(width: 64, alignment: .leading)
      Slider(value: Binding(get: { value }, set: { change($0) }), in: range) { editing in if !editing { model.endStyleLive(undo) } }
        .tint(VA.text)
        .accessibilityIdentifier(id)
    }
    .padding(.horizontal, 16)
  }
}

/// One row for any colour: an eyedropper that samples the picture, a wheel for any colour, a divider, then the swatches.
struct TextColorRow: View {
  /// The colour now (nil: off, or none yet).
  let current: String?
  /// "Off", for a part that can be (a stroke, a glow…).
  var off: (() -> Void)?
  let eyedrop: () -> Void
  let pick: (String) -> Void
  /// Where each swatch's accessibility identifier starts (a caption's parts have their own).
  var idPrefix = "timeline.textColor."

  /// The person's own colours, newest first, on this device for every project: the + keeps the colour now, press and hold
  /// takes one off. At most twelve.
  @AppStorage("myColors") private var mineList = ""
  private var mine: [String] { mineList.split(separator: ",").map(String.init) }
  static let mostMine = 12

  /// White, three greys, black, yellow, orange, crimson, purple, blue, green, then pinks to magenta, then the deep
  /// magentas, the rose pinks and the reds.
  static let swatches = ["#ffffff", "#a8a8a8", "#747474", "#373737", "#000000", "#edc518", "#f36b05", "#eb004b", "#b800f6",
                         "#0a8af7", "#0ec511", "#fac7f2", "#f568c8", "#f24bb5", "#f019a2",
                         "#c8007c", "#a30068", "#7f005a", "#f8a2c5", "#f46ba7", "#f34e75", "#f12958", "#da021b", "#a3071c",
                         "#8c002d", "#f8a59f"]

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        Button(action: eyedrop) {
          Image(systemName: "eyedropper").font(.system(size: 15, weight: .medium)).foregroundStyle(VA.text)
            .frame(width: 34, height: 34).background(VA.bg, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pick a colour from the picture")
        .accessibilityIdentifier("timeline.textEyedropper")
        ColorPicker("Any colour", selection: Binding(get: { current.flatMap { Color(css: $0) } ?? .white }, set: { c in
          if let hex = UIColor(c).hexString { pick(hex) }
        }), supportsOpacity: false)
        .labelsHidden()
        .frame(width: 34, height: 34)
        .accessibilityIdentifier("timeline.textColorWheel")
        Rectangle().fill(VA.line).frame(width: 1, height: 26)
        // my colours: the colour now kept with +, then those kept (press and hold for Remove)
        let keep = current.map { $0.lowercased() }.flatMap { Graphics.color(hex: $0) == nil || mine.contains($0) ? nil : $0 }
        Button { if let keep { mineList = ([keep] + mine).prefix(Self.mostMine).joined(separator: ",") } } label: {
          Image(systemName: "plus").font(.system(size: 14, weight: .semibold)).foregroundStyle(keep == nil ? VA.dim : VA.text)
            .frame(width: 32, height: 32).overlay(Circle().strokeBorder(VA.line, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
        }
        .buttonStyle(.plain)
        .disabled(keep == nil)
        .accessibilityLabel("Keep this colour in my colours")
        .accessibilityIdentifier("timeline.myColorAdd")
        ForEach(mine, id: \.self) { hex in
          let on = current?.lowercased() == hex
          Button { pick(hex) } label: {
            Circle().fill(Color(css: hex) ?? .white).frame(width: 32, height: 32)
              .overlay(Circle().strokeBorder(on ? VA.text : VA.line, lineWidth: on ? 2.5 : 1))
          }
          .buttonStyle(.plain)
          .contextMenu { Button("Remove from my colours", role: .destructive) { mineList = mine.filter { $0 != hex }.joined(separator: ",") } }
          .accessibilityLabel("My colour \(hex)")
          .accessibilityAddTraits(on ? .isSelected : [])
          .accessibilityAction(named: "Remove from my colours") { mineList = mine.filter { $0 != hex }.joined(separator: ",") }
          .accessibilityIdentifier("timeline.myColor." + hex.dropFirst())
        }
        if !mine.isEmpty { Rectangle().fill(VA.line).frame(width: 1, height: 26) }
        if let off {
          Button(action: off) {
            Circle().fill(VA.bg).frame(width: 32, height: 32)
              .overlay(Image(systemName: "circle.slash").font(.system(size: 16)).foregroundStyle(VA.dim))
              .overlay(Circle().strokeBorder(current == nil ? VA.text : VA.line, lineWidth: current == nil ? 2.5 : 1))
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Off")
          .accessibilityAddTraits(current == nil ? .isSelected : [])
          .accessibilityIdentifier("timeline.textPartOff")
        }
        ForEach(Self.swatches, id: \.self) { hex in
          let on = current?.lowercased() == hex
          Button { pick(hex) } label: {
            Circle().fill(Color(css: hex) ?? .white).frame(width: 32, height: 32)
              .overlay(Circle().strokeBorder(on ? VA.text : VA.line, lineWidth: on ? 2.5 : 1))
          }
          .buttonStyle(.plain)
          .accessibilityLabel(hex)
          .accessibilityAddTraits(on ? .isSelected : [])
          .accessibilityIdentifier(idPrefix + hex.dropFirst())
        }
      }
      .padding(.horizontal, 12).padding(.vertical, 2)
    }
  }
}

/// The eyedropper over the preview: drag or click on the picture, a loupe shows the colour under the pointer, and letting go
/// takes it.
struct ColorSampler: View {
  let image: UIImage
  let pick: (String) -> Void
  let cancel: () -> Void
  /// As the pointer moves (Chroma key's colour knocked out live).
  var live: ((String) -> Void)? = nil
  /// Chroma key's ring: on the picture before any press, in its middle, checkered with a centre dot and "Drag to select
  /// color" until the first drag (or showing `initialColour` when reopening on an already-keyed clip/overlay); a press
  /// takes it to the pointer and it follows, and it stays where it's let go (the colour there picked) for another drag,
  /// until the picking ends (the editor's `sampling`). Without it (the other eyedroppers) nothing shows until a press,
  /// and letting go ends the picking.
  var ring = false
  /// The already-picked chroma colour when reopening Color picker on a keyed clip or overlay; nil starts the ring empty.
  var initialColour: String? = nil
  @State private var finger: CGPoint?
  @State private var colour: String?
  /// Where the ring is, as shares of the picture's width and height, and the colour in its band (nil: empty/checkered).
  @State private var ringAt = CGPoint(x: 0.5, y: 0.5)
  @State private var ringColour: String?

  var body: some View {
    GeometryReader { g in
      ZStack(alignment: .topLeading) {
        Color.black.opacity(0.001)
          .contentShape(Rectangle())
          .gesture(DragGesture(minimumDistance: 0)
            .onChanged { v in
              // (a drag gone past the picture's edge picks from its edge)
              let at = CGPoint(x: min(1, max(0, v.location.x / max(1, g.size.width))), y: min(1, max(0, v.location.y / max(1, g.size.height))))
              finger = CGPoint(x: at.x * g.size.width, y: at.y * g.size.height)
              colour = Self.sample(image, at: at)
              if ring { ringAt = at; ringColour = colour }
              if let colour { live?(colour) }
            }
            .onEnded { _ in
              finger = nil
              if let colour { pick(colour) } else { cancel() }
            })
          .accessibilityElement()
          .accessibilityLabel("Pick a colour from the picture")
          .accessibilityAddTraits(.isButton)
          .accessibilityIdentifier("timeline.textSampler")
          // (VoiceOver's double tap: the colour under the ring, or the picture's middle, as its tap there picked before)
          .accessibilityAction {
            guard let c = ring ? (ringColour ?? Self.sample(image, at: ringAt)) : Self.sample(image, at: CGPoint(x: 0.5, y: 0.5)) else { cancel(); return }
            if ring { ringColour = c }
            live?(c)
            pick(c)
          }
        if ring {
          let rx = ringAt.x * g.size.width, ry = ringAt.y * g.size.height
          PickerRing(colour: ringColour)
            .position(x: rx, y: ry)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("Color picker ring")
            .accessibilityValue("at \(Int((ringAt.x * 100).rounded()))% \(Int((ringAt.y * 100).rounded()))%" + (ringColour.map { ", " + $0 } ?? ", empty"))
            .accessibilityIdentifier("timeline.chroma.ring")
          if ringColour == nil {
            Text("Drag to select color")
              .font(.caption2.weight(.semibold))
              .foregroundStyle(.white)
              .padding(.horizontal, 8).padding(.vertical, 3)
              .background(.black.opacity(0.65), in: Capsule())
              .fixedSize()
              .position(x: min(max(72, rx), max(72, g.size.width - 72)), y: min(max(18, g.size.height - 18), ry + 46))
              .allowsHitTesting(false)
              .accessibilityIdentifier("timeline.chroma.hint")
          }
        } else if let finger {
          Circle().strokeBorder(.white, lineWidth: 1.5).frame(width: 18, height: 18).position(finger).allowsHitTesting(false)
        }
        if let finger, let colour {
          Circle().fill(Color(css: colour) ?? .white).frame(width: 56, height: 56)
            .overlay(Circle().strokeBorder(.white, lineWidth: 3))
            .position(x: finger.x, y: max(40, finger.y - (ring ? 72 : 56)))   // (clear of the ring round the pointer)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
      }
    }
    .onAppear { if ring, ringColour == nil { ringColour = initialColour } }
  }

  /// The colour at a place in the picture (0…1), as "#rrggbb".
  static func sample(_ image: UIImage, at p: CGPoint) -> String? {
    guard let cg = image.cgImage else { return nil }
    let x = Int(max(0, min(CGFloat(cg.width - 1), p.x * CGFloat(cg.width)))), y = Int(max(0, min(CGFloat(cg.height - 1), p.y * CGFloat(cg.height))))
    guard let one = cg.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return nil }
    var px: [UInt8] = [0, 0, 0, 0]
    let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    ctx?.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return String(format: "#%02x%02x%02x", px[0], px[1], px[2])
  }
}

/// Chroma key's ring on the picture (ColorSampler): when empty (`colour == nil`), a grey-and-white checkered band with
/// a tiny square dot at its centre; once a colour is picked, a solid band of that colour between two thin white lines,
/// the middle left clear, so what's being picked shows inside it.
private struct PickerRing: View {
  let colour: String?
  var body: some View {
    ZStack {
      if let colour, let fill = Color(css: colour) {
        Circle().strokeBorder(fill, lineWidth: 10)
      } else {
        Canvas { ctx, size in
          let cell: CGFloat = 5
          var y: CGFloat = 0
          var row = 0
          while y < size.height {
            var x: CGFloat = 0
            var col = 0
            while x < size.width {
              let light = (row + col).isMultiple(of: 2)
              ctx.fill(Path(CGRect(x: x, y: y, width: cell, height: cell)), with: .color(light ? .white : Color(white: 0.65)))
              x += cell; col += 1
            }
            y += cell; row += 1
          }
        }
        .mask(Circle().strokeBorder(.black, lineWidth: 10))
        Rectangle()
          .fill(.white)
          .overlay(Rectangle().stroke(.black.opacity(0.6), lineWidth: 0.75))
          .frame(width: 4, height: 4)
      }
      Circle().strokeBorder(.white, lineWidth: 1.5)
      Circle().strokeBorder(.white, lineWidth: 1.5).padding(9)
    }
    .frame(width: 64, height: 64)
    .shadow(color: .black.opacity(0.35), radius: 2)
  }
}

extension UIColor {
  /// "#rrggbb".
  var hexString: String? {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    guard getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
    return String(format: "#%02x%02x%02x", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
  }
}

/// "Styling “…”" over a panel that sets the picked words alone, and Whole text to set the whole text again.
struct TextStylingWordsLine: View {
  let model: TimelineEditorModel
  let t: TimelineCut.TextItem?
  let words: Range<Int>
  var body: some View {
    let chosen = t.map { Array($0.lines.joined(separator: "\n")) }.map { c in String(c[min(words.lowerBound, c.count)..<min(words.upperBound, c.count)]) } ?? ""
    HStack(spacing: 8) {
      Text("Styling \u{201C}\(chosen)\u{201D}").font(.footnote).foregroundStyle(VA.text).lineLimit(1)
      Spacer()
      Button("Whole text") { model.wordRange = nil }.font(.footnote.weight(.semibold)).foregroundStyle(VA.gold)
        .accessibilityIdentifier("timeline.textWholeText")
    }
    .padding(.horizontal, 16)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("timeline.textStylingWords")
  }
}
