// Per-word caption Highlight panel (Captions › Highlight + Highlight style):
// - Header: Cancel | Highlight | Done
// - Count line: "N selected"
// - Timestamped transcript with wrapped tappable word chips; tapping any word toggles highlight immediately and scrubs
//   the playhead to that line so the highlighted word updates live on the preview.
// - Bottom bar: Auto highlight (picks each line's keyword via CaptionWordMarks), Highlight style (Fonts | Styles), Remove all.
// - Highlight style panel: bundled offline Fonts (Caveat, Pacifico, Yellowtail, Vujahday Script, Dancing Script, …) with
//   search, plus Styles (quick colour/outline presets, Text & Stroke swatches, Size 100%–180%, Bold & Italic).
import SwiftUI
import VideoAgentCore

struct CaptionHighlightPanel: View {
  let model: TimelineEditorModel
  let close: () -> Void
  /// When embedded inside CaptionStylePanel's Accent tab, hides the standalone Cancel/Done sheet header.
  var embedded = false
  @State private var styling = false
  @State private var styleTab = StyleTab.fonts
  @State private var fontQuery = ""
  /// Optional focused word key for per-word accent overrides (`nil` = edits global accent style for all highlighted words).
  @State private var focusedWord: (key: String, text: String)?
  /// Snapshot taken on open so Cancel restores highlights cleanly.
  @State private var initial: CaptionHighlights?
  @State private var captured = false
  @State private var liveScale: Double?

  enum StyleTab: String, CaseIterable { case fonts = "Fonts", styles = "Styles" }

  private var highlights: CaptionHighlights { model.cut.captionEdits.highlights ?? CaptionHighlights() }
  private var picked: Set<String> { Set(highlights.words) }

  /// The active style being edited (either the focused word's merged style, or the global highlight style).
  private var editingStyle: CaptionHighlights.Style {
    if let fw = focusedWord, picked.contains(fw.key) { return highlights.style(for: fw.key) }
    return highlights.style
  }

  /// Quick preset combos (text color, outline color), yellow + black outline first.
  private static let presets: [(id: String, text: String, outline: String)] = [
    ("yellow-black", "#F6D93B", "#000000"),
    ("white-black", "#FFFFFF", "#000000"),
    ("red-black", "#FF3B30", "#000000"),
    ("orange-black", "#FF9F0A", "#000000"),
    ("blue-black", "#0A84FF", "#000000"),
    ("green-black", "#30D158", "#000000"),
    ("pink-black", "#FF2D92", "#000000"),
    ("yellow-plain", "#F6D93B", ""),
  ]
  private static let textColors = ["#F6D93B", "#FFFFFF", "#111111", "#FF3B30", "#FF9F0A", "#FF2D92", "#BF5AF2", "#0A84FF", "#64D2FF", "#30D158"]
  private static let outlineColors: [(label: String, hex: String)] = [
    ("None", ""), ("Black", "#000000"), ("White", "#FFFFFF"), ("Yellow", "#F6D93B"), ("Red", "#FF3B30"), ("Blue", "#0A84FF"),
  ]
  private static let pillColors: [(label: String, hex: String)] = [
    ("None", ""), ("Red", "#FF3B30"), ("Yellow", "#FFD60A"), ("Blue", "#0A84FF"), ("Green", "#30D158"), ("Pink", "#FF2D92"), ("Purple", "#BF5AF2"), ("Black", "#111111"), ("White", "#FFFFFF"),
  ]
  private static let glowColors: [(label: String, hex: String)] = [
    ("None", ""), ("Yellow", "#FFD60A"), ("Cyan", "#00E5FF"), ("Pink", "#FF2D92"), ("Green", "#30D158"), ("Orange", "#FF9F0A"), ("White", "#FFFFFF"),
  ]
  private static let emojis = ["", "🔥", "💡", "✅", "💰", "🚀", "❤️", "🎯", "⚡", "👀", "🤯", "🏆", "✨"]

  var body: some View {
    Group {
      if styling { stylePanel } else { wordPicker }
    }
    .background(VA.card)
    .onAppear {
      if !captured {
        initial = model.cut.captionEdits.highlights
        captured = true
      }
    }
  }

  // MARK: Word Picker

  private var wordPicker: some View {
    let lines = model.captionLines
    return VStack(spacing: 0) {
      if !embedded {
        ZStack {
          Text("Highlight").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
          HStack {
            Button("Cancel") {
              model.setCaptionHighlights(initial, undoName: "Cancel highlight")
              close()
            }
            .foregroundStyle(VA.text)
            .accessibilityIdentifier("timeline.highlightCancel")
            Spacer()
            Button("Done", action: close)
              .foregroundStyle(VA.text)
              .accessibilityIdentifier("timeline.highlightDone")
          }
        }
        .padding(.horizontal, 12).frame(height: 44)
        Rectangle().fill(VA.line).frame(height: 1)
      }
      HStack {
        Text("\(picked.count) accented\(picked.count > 0 ? " · press and hold a word to style it alone" : "")")
          .font(.caption).foregroundStyle(VA.dim)
          .accessibilityIdentifier("timeline.highlightStatus")
        Spacer()
      }
      .padding(.horizontal, 16).padding(.vertical, 6)
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 14) {
          ForEach(Array(lines.enumerated()), id: \.element.key) { i, line in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
              Button { model.pause(); model.scrub(to: line.start + 0.05) } label: {
                Text(TimelineEditor.clock(line.start)).font(.caption.monospacedDigit()).foregroundStyle(VA.dim)
              }
              .buttonStyle(.plain)
              WrapLayout(spacing: 6) {
                ForEach(Array(zip(line.wordIDs, line.words.enumerated())).map { (j: $0.1.offset, w: $0.1.element, id: $0.0) }, id: \.id) { e in
                  wordChip(e.w, line: line, id: "timeline.highlightWord.\(i).\(e.j)")
                }
              }
            }
          }
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
      }
      Rectangle().fill(VA.line).frame(height: 1)
      HStack(spacing: 0) {
        bottom("Auto highlight", "sparkles", id: "timeline.highlightAuto") {
          model.autoHighlightCaptions()
          if let first = lines.first { model.scrub(to: first.start + 0.05) }
        }
        bottom("Accent style", "textformat", id: "timeline.highlightStyle") {
          focusedWord = nil
          styling = true
        }
        .disabled(picked.isEmpty).opacity(picked.isEmpty ? 0.4 : 1)
        bottom("Remove all", "eraser", id: "timeline.highlightClear") {
          focusedWord = nil
          model.clearCaptionHighlights()
        }
        .disabled(picked.isEmpty).opacity(picked.isEmpty ? 0.4 : 1)
      }
      .padding(.horizontal, 10)
    }
  }

  private func wordChip(_ w: TimelineCaption.Word, line: TimelineCaption, id: String) -> some View {
    let on = w.key.map(picked.contains) ?? false
    let hasCustom = w.key.flatMap { highlights.wordStyles?[$0] } != nil
    let emo = w.key.flatMap { highlights.wordStyles?[$0]?.emoji }
    return Button {
      guard let k = w.key else { return }
      model.pause()
      model.scrub(to: line.start + 0.05)
      model.toggleCaptionHighlight(k)
      if !picked.contains(k) { focusedWord = (k, w.text) }
    } label: {
      HStack(spacing: 3) {
        if let emo, !emo.isEmpty { Text(emo).font(.caption2) }
        Text(w.text)
          .font(.subheadline.weight(on ? .semibold : .regular))
          .foregroundStyle(on ? Color.black : VA.text.opacity(w.key == nil ? 0.4 : 0.88))
        if hasCustom {
          Circle().fill(Color.black.opacity(0.65)).frame(width: 5, height: 5)
        }
      }
      .padding(.horizontal, 8).padding(.vertical, 4)
      .background(on ? VA.gold : VA.ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }
    .buttonStyle(.plain)
    .disabled(w.key == nil)
    .contextMenu {
      if let k = w.key {
        Button("Style '\(w.text)' individually", systemImage: "paintbrush") {
          model.pause()
          model.scrub(to: line.start + 0.05)
          if !picked.contains(k) { model.toggleCaptionHighlight(k) }
          focusedWord = (k, w.text)
          styling = true
        }
        if hasCustom {
          Button("Reset '\(w.text)' to shared style", systemImage: "arrow.uturn.backward") {
            var h = highlights
            h.wordStyles?.removeValue(forKey: k)
            if h.wordStyles?.isEmpty == true { h.wordStyles = nil }
            model.setCaptionHighlights(h, undoName: "Reset word accent")
          }
        }
      }
    }
    .accessibilityLabel(w.text)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier(id)
  }

  // MARK: Highlight Style Panel (Fonts | Styles)

  private var stylePanel: some View {
    let st = editingStyle
    let perWord = focusedWord.map { picked.contains($0.key) } ?? false
    return VStack(spacing: 0) {
      HStack(spacing: 18) {
        ForEach(StyleTab.allCases, id: \.self) { t in
          Button { styleTab = t } label: {
            Text(t.rawValue)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(styleTab == t ? VA.text : VA.dim)
              .padding(.vertical, 10)
              .overlay(alignment: .bottom) { if styleTab == t { Capsule().fill(VA.gold).frame(width: 22, height: 2) } }
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(styleTab == t ? .isSelected : [])
          .accessibilityIdentifier("timeline.highlightStyleTab.\(t.rawValue.lowercased())")
        }
        Spacer()
        Button { styling = false } label: {
          Image(systemName: "checkmark").font(.system(size: 16, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 40)
        }
        .accessibilityLabel("Done")
        .accessibilityIdentifier("timeline.highlightStyleDone")
      }
      .padding(.horizontal, 16)
      Rectangle().fill(VA.line).frame(height: 1)
      if let fw = focusedWord, perWord {
        HStack(spacing: 8) {
          Button { focusedWord = nil } label: {
            Text("All words").font(.caption.weight(.medium))
              .foregroundStyle(VA.text).padding(.horizontal, 10).frame(height: 26)
              .background(VA.bg, in: Capsule())
          }
          .buttonStyle(.plain)
          Text("Only “\(fw.text)”").font(.caption.weight(.semibold))
            .foregroundStyle(.black).padding(.horizontal, 10).frame(height: 26)
            .background(VA.gold, in: Capsule())
          Spacer()
          if highlights.wordStyles?[fw.key] != nil {
            Button("Reset") {
              var h = highlights
              h.wordStyles?.removeValue(forKey: fw.key)
              if h.wordStyles?.isEmpty == true { h.wordStyles = nil }
              model.setCaptionHighlights(h, undoName: "Reset word accent")
            }
            .font(.caption).foregroundStyle(VA.dim).buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
      }
      switch styleTab {
      case .fonts: fontsTab(st)
      case .styles: stylesTab(st)
      }
      Spacer(minLength: 0)
    }
  }

  private func fontsTab(_ st: CaptionHighlights.Style) -> some View {
    let q = fontQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    let shown = q.isEmpty ? CaptionHighlights.fonts : CaptionHighlights.fonts.filter {
      "\($0.family) \($0.category)".localizedCaseInsensitiveContains(q)
    }
    return VStack(spacing: 8) {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(VA.dim)
        TextField("Search highlight fonts", text: $fontQuery).font(.footnote).foregroundStyle(VA.text)
          .textInputAutocapitalization(.never).autocorrectionDisabled()
          .accessibilityIdentifier("timeline.highlightFontSearch")
        if !fontQuery.isEmpty {
          Button { fontQuery = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(VA.dim) }
            .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 10).frame(height: 32).background(VA.bg, in: Capsule())
      .padding(.horizontal, 12).padding(.top, 8)
      ScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
          if q.isEmpty {
            let matchOn = st.fontFamily == nil
            Button { updateStyle { $0.fontFamily = nil } } label: {
              Text("Match caption").font(.caption.weight(.semibold)).foregroundStyle(VA.text).lineLimit(1).minimumScaleFactor(0.7)
                .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: 44)
                .background(CaptionStylePanel.tile, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(matchOn ? VA.text : .clear, lineWidth: 2))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(matchOn ? .isSelected : [])
            .accessibilityIdentifier("timeline.highlightFont.match")
          }
          ForEach(shown) { f in
            let on = st.fontFamily?.caseInsensitiveCompare(f.family) == .orderedSame
            Button { updateStyle { $0.fontFamily = f.family } } label: {
              VStack(spacing: 1) {
                Text(f.family)
                  .font(.custom(f.family, size: 17))
                  .foregroundStyle(VA.text)
                  .lineLimit(1).minimumScaleFactor(0.6)
                Text(f.category).font(.system(size: 9)).foregroundStyle(VA.dim)
              }
              .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: 44)
              .background(CaptionStylePanel.tile, in: RoundedRectangle(cornerRadius: 6))
              .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(on ? VA.text : .clear, lineWidth: 2))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(f.family)
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityIdentifier("timeline.highlightFont.\(f.family.replacingOccurrences(of: " ", with: ""))")
          }
        }
        .padding(.horizontal, 12).padding(.bottom, 12)
      }
    }
  }

  private func stylesTab(_ st: CaptionHighlights.Style) -> some View {
    let curColor = st.resolvedColor.uppercased()
    let curOutline = st.resolvedOutline.uppercased()
    let shownScale = liveScale ?? st.resolvedScale
    return ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        // Preset Aa tiles
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(Self.presets, id: \.id) { p in
              let on = curColor == p.text.uppercased() && curOutline == p.outline.uppercased()
              Button {
                updateStyle { $0.textColor = p.text; $0.outlineColor = p.outline }
              } label: {
                ZStack {
                  CaptionStylePanel.tile
                  Text("Aa")
                    .font(.system(size: 18, weight: .heavy))
                    .foregroundStyle(Color(vaHex: p.text) ?? .yellow)
                    .shadow(color: p.outline.isEmpty ? .clear : (Color(vaHex: p.outline) ?? .black), radius: 1, x: 0, y: 1)
                }
                .frame(width: 48, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? VA.text : .clear, lineWidth: 2))
              }
              .buttonStyle(.plain)
              .accessibilityIdentifier("timeline.highlightPreset.\(p.id)")
            }
          }
        }
        // Text colour swatches
        VStack(alignment: .leading, spacing: 6) {
          Text("Text").font(.caption).foregroundStyle(VA.dim)
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
              ForEach(Self.textColors, id: \.self) { hex in
                let on = curColor == hex.uppercased()
                Button { updateStyle { $0.textColor = hex } } label: {
                  Circle().fill(Color(vaHex: hex) ?? .yellow).frame(width: 28, height: 28)
                    .overlay(Circle().strokeBorder(on ? VA.text : VA.line, lineWidth: on ? 2.5 : 1))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("timeline.highlightColor.\(hex)")
              }
            }
          }
        }
        // Outline colour swatches
        VStack(alignment: .leading, spacing: 6) {
          Text("Stroke").font(.caption).foregroundStyle(VA.dim)
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
              ForEach(Self.outlineColors, id: \.label) { item in
                let on = curOutline == item.hex.uppercased()
                Button { updateStyle { $0.outlineColor = item.hex } } label: {
                  if item.hex.isEmpty {
                    Image(systemName: "circle.slash").font(.system(size: 16)).foregroundStyle(VA.dim)
                      .frame(width: 28, height: 28).background(VA.bg, in: Circle())
                      .overlay(Circle().strokeBorder(on ? VA.text : VA.line, lineWidth: on ? 2.5 : 1))
                  } else {
                    Circle().fill(Color(vaHex: item.hex) ?? .black).frame(width: 28, height: 28)
                      .overlay(Circle().strokeBorder(on ? VA.text : VA.line, lineWidth: on ? 2.5 : 1))
                  }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.label)
                .accessibilityIdentifier("timeline.highlightOutline.\(item.label.lowercased())")
              }
            }
          }
        }
        // Background pill swatches
        VStack(alignment: .leading, spacing: 6) {
          Text("Background pill").font(.caption).foregroundStyle(VA.dim)
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
              let curBg = (st.backgroundColor ?? "").uppercased()
              ForEach(Self.pillColors, id: \.label) { item in
                let on = curBg == item.hex.uppercased()
                Button { updateStyle { $0.backgroundColor = item.hex } } label: {
                  if item.hex.isEmpty {
                    Image(systemName: "circle.slash").font(.system(size: 16)).foregroundStyle(VA.dim)
                      .frame(width: 28, height: 28).background(VA.bg, in: Circle())
                      .overlay(Circle().strokeBorder(on ? VA.text : VA.line, lineWidth: on ? 2.5 : 1))
                  } else {
                    Circle().fill(Color(vaHex: item.hex) ?? .red).frame(width: 28, height: 28)
                      .overlay(Circle().strokeBorder(on ? VA.text : VA.line, lineWidth: on ? 2.5 : 1))
                  }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.label)
                .accessibilityIdentifier("timeline.highlightBg.\(item.label.lowercased())")
              }
            }
          }
        }
        // Glow swatches
        VStack(alignment: .leading, spacing: 6) {
          Text("Glow").font(.caption).foregroundStyle(VA.dim)
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
              let curGlow = (st.glowColor ?? "").uppercased()
              ForEach(Self.glowColors, id: \.label) { item in
                let on = curGlow == item.hex.uppercased()
                Button { updateStyle { $0.glowColor = item.hex } } label: {
                  if item.hex.isEmpty {
                    Image(systemName: "circle.slash").font(.system(size: 16)).foregroundStyle(VA.dim)
                      .frame(width: 28, height: 28).background(VA.bg, in: Circle())
                      .overlay(Circle().strokeBorder(on ? VA.text : VA.line, lineWidth: on ? 2.5 : 1))
                  } else {
                    Circle().fill(Color(vaHex: item.hex) ?? .yellow).frame(width: 28, height: 28)
                      .overlay(Circle().strokeBorder(on ? VA.text : VA.line, lineWidth: on ? 2.5 : 1))
                  }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.label)
                .accessibilityIdentifier("timeline.highlightGlow.\(item.label.lowercased())")
              }
            }
          }
        }
        // Scale slider (100%–180%)
        HStack(spacing: 8) {
          Text("Size").font(.caption).foregroundStyle(VA.dim).frame(width: 48, alignment: .leading)
          Slider(value: Binding(
            get: { shownScale },
            set: { v in liveScale = v; updateStyle(live: true) { $0.scale = v } }
          ), in: CaptionHighlights.Style.scaleRange) { editing in
            if !editing, let v = liveScale {
              updateStyle { $0.scale = v }
              liveScale = nil
            }
          }
          .tint(VA.text)
          .accessibilityIdentifier("timeline.highlightSize")
          Text("\(Int((shownScale * 100).rounded()))%").font(.caption.monospacedDigit()).foregroundStyle(VA.text).frame(width: 42, alignment: .trailing)
        }
        // Bold / Italic / Underline toggles
        HStack(spacing: 8) {
          togglePill("Bold", icon: "bold", on: st.bold == true, id: "timeline.highlightBold") {
            updateStyle { $0.bold = $0.bold == true ? false : true }
          }
          togglePill("Italic", icon: "italic", on: st.italic == true, id: "timeline.highlightItalic") {
            updateStyle { $0.italic = $0.italic == true ? false : true }
          }
          togglePill("Underline", icon: "underline", on: st.underline == true, id: "timeline.highlightUnderline") {
            updateStyle { $0.underline = $0.underline == true ? false : true }
          }
        }
        // Word emoji picker
        VStack(alignment: .leading, spacing: 6) {
          Text("Emoji above word").font(.caption).foregroundStyle(VA.dim)
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
              let curEmo = st.emoji ?? ""
              ForEach(Self.emojis, id: \.self) { em in
                let on = curEmo == em
                Button { updateStyle { $0.emoji = em.isEmpty ? nil : em } } label: {
                  Group {
                    if em.isEmpty {
                      Image(systemName: "circle.slash").font(.system(size: 14)).foregroundStyle(VA.dim)
                    } else {
                      Text(em).font(.system(size: 18))
                    }
                  }
                  .frame(width: 34, height: 32)
                  .background(on ? VA.gold.opacity(0.28) : VA.bg, in: RoundedRectangle(cornerRadius: 8))
                  .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? VA.gold : .clear, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
              }
            }
          }
        }
      }
      .padding(.horizontal, 16).padding(.vertical, 12)
    }
  }

  private func togglePill(_ title: String, icon: String, on: Bool, id: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Label(title, systemImage: icon).font(.caption.weight(.medium))
        .foregroundStyle(on ? Color.black : VA.text)
        .padding(.horizontal, 12).frame(height: 30)
        .background(on ? VA.text : VA.bg, in: Capsule())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier(id)
  }

  private func updateStyle(live: Bool = false, _ edit: (inout CaptionHighlights.Style) -> Void) {
    var h = highlights
    if let fw = focusedWord, picked.contains(fw.key) {
      var ws = h.wordStyles ?? [:]
      var ov = ws[fw.key] ?? CaptionHighlights.Style()
      edit(&ov)
      if ov.isEmpty { ws.removeValue(forKey: fw.key) } else { ws[fw.key] = ov }
      h.wordStyles = ws.isEmpty ? nil : ws
    } else {
      edit(&h.style)
    }
    model.setCaptionHighlights(h, undoName: live ? nil : "Highlight style")
  }

  private func bottom(_ title: String, _ icon: String, id: String, _ action: @escaping () -> Void) -> some View {
    Button(action: action) {
      VStack(spacing: 4) {
        Image(systemName: icon).font(.system(size: 17))
        Text(title).font(.caption2).lineLimit(1)
      }
      .foregroundStyle(VA.text).frame(maxWidth: .infinity).frame(height: 52)
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier(id)
  }
}

private extension Color {
  init?(vaHex hex: String) {
    let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
    guard s.count == 6, let v = UInt64(s, radix: 16) else { return nil }
    self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
  }
}
