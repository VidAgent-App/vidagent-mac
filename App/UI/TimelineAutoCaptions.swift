// Auto captions: a sheet with Spoken language
// and four looks, then Generate: the captions on, one undo step, a note, the first caption selected. A language other
// than the one the clips were read in reads them again first, with a progress box and Cancel. Auto detect is left out.
// Generate from, first: a small sheet listing Video and Voiceover with a tick each (Voiceover dimmed when the edit has
// none), Done (dimmed with neither ticked, and saying so); the row then reads All, Video or Voiceover. Each opening
// starts with everything the edit has ticked. What's picked is kept on the edit as captions.source (only when something
// the edit has was left out), in Generate's one undo step. Advanced options, under the looks, folds out to Auto highlight
// (when the caption styles are offered) and Identify filler words (Edit captions marks them), both remembered on the
// device for the next time.
import SwiftUI
import VideoAgentCore

struct AutoCaptionsSheet: View {
  let model: TimelineEditorModel
  let close: () -> Void
  var importSubtitles: (() -> Void)? = nil
  /// Manual script / Add captions entry.
  var addManualCaptions: (() -> Void)? = nil
  /// The looks offered: the first four of the styles, Default drawn as our Classic.
  private var looks: [CaptionStyle] {
    var list = [CaptionStyle.named("classic")] + CaptionCatalog.shared.styles.filter { $0.id != "classic" }
    if style != "classic", !list.prefix(4).contains(where: { $0.id == style }),
       let chosen = CaptionCatalog.shared.styles.first(where: { $0.id == style }) {
      list.removeAll { $0.id == style }
      list.insert(chosen, at: 1)
    }
    return Array(list.prefix(4))
  }
  @State private var style = "classic"
  @State private var languages: [Locale] = [Transcriber.defaultLocale]
  @State private var language = ""
  @State private var advanced = false
  @State private var browsingAllStyles = false
  /// Generate from: what's ticked, and whether the edit has a voice-over to tick.
  @State private var sources: Set<CaptionSource> = [.video]
  @State private var hasVoiceover = false
  @State private var choosingSource = false
  @AppStorage(AutoCaptionsOptions.highlightKey) private var highlight = false
  @AppStorage(AutoCaptionsOptions.fillersKey) private var fillers = false
  /// The language the sheet starts on: the project's, else the one its speech was read in when that's the device's
  /// language (English (Australia) on an Australian Mac still starts on English (US), what a project with none was read
  /// in, so Generate doesn't read everything again), else the device's own (its region first). The
  /// device's list is sorted, so "the first English" was English (Australia) on every English device, a US one too, and
  /// Generate read every clip again.
  static func startingLanguage(saved: String?, offered: [Locale], system: Locale = .current,
                               readIn: Locale = Transcriber.defaultLocale) -> String {
    let ids = offered.map { $0.identifier(.bcp47) }
    if let saved, !saved.isEmpty { return saved }
    let lang = system.language.languageCode?.identifier
    if lang == readIn.language.languageCode?.identifier, ids.contains(readIn.identifier(.bcp47)) { return readIn.identifier(.bcp47) }
    return ids.first { $0 == system.identifier(.bcp47) }
      ?? offered.first { $0.language.languageCode?.identifier == lang }?.identifier(.bcp47)
      ?? ids.first ?? readIn.identifier(.bcp47)
  }

  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 16) {
        ScrollViewReader { proxy in
          ScrollView { options }.scrollBounceBehavior(.basedOnSize)
            .onChange(of: advanced) {
              guard advanced else { return }
              Task { try? await Task.sleep(for: .milliseconds(80)); withAnimation { proxy.scrollTo("advanced", anchor: .bottom) } }   // once its rows are laid out
            }
        }
        if let p = model.captionsProgress {
          VStack(spacing: 8) {
            Text("Reading the video's speech… \(Int((p * 100).rounded()))%").font(.footnote).foregroundStyle(VA.text)
            ProgressView(value: p).tint(VA.gold)
            Button("Cancel") { model.cancelCaptionsRead() }.font(.footnote).foregroundStyle(VA.text)
              .accessibilityIdentifier("timeline.autoCaptionsCancel")
          }
          .accessibilityElement(children: .contain)
        } else {
          Button {
            runGenerate()
          } label: {
            Text("Generate").font(.subheadline.weight(.semibold)).foregroundStyle(.black)
              .frame(maxWidth: .infinity, minHeight: 44).background(VA.gold, in: RoundedRectangle(cornerRadius: 8))
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("timeline.autoCaptionsGenerate")
          if let importSubtitles {
            Button(action: importSubtitles) {
              Label("Import subtitles (.srt)", systemImage: "square.and.arrow.down").font(.footnote).foregroundStyle(VA.text)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("timeline.autoCaptionsImport")
          }
        }
      }
      .padding(16)
      .navigationTitle("Auto captions")
      .navigationBarTitleDisplayMode(.inline)
      .navigationDestination(isPresented: $browsingAllStyles) {
        AutoCaptionsAllStylesView(selected: $style) {
          browsingAllStyles = false
          runGenerate()
        }
      }
      .toolbar {
        // while the speech is being read only Cancel closes it, so the captions it's making aren't lost with the sheet
        ToolbarItem(placement: .cancellationAction) { Button("Close", action: close).disabled(model.captionsProgress != nil).accessibilityIdentifier("timeline.autoCaptionsClose") }
      }
    }
    .interactiveDismissDisabled(model.captionsProgress != nil)
    .presentationDetents([.medium, .large])
    .preferredColorScheme(.dark)
    .task {
      var list = await Transcriber.languages()
      if list.isEmpty { list = [Transcriber.defaultLocale] }            // when the device offers none
      languages = list
      language = Self.startingLanguage(saved: model.store.settings.speechLanguage, offered: list)
    }
    .task {
      hasVoiceover = model.captionSources().voiceover
      sources = hasVoiceover ? [.video, .voiceover] : [.video]
    }
    .sheet(isPresented: $choosingSource) {
      CaptionSourceSheet(picked: sources, hasVoiceover: hasVoiceover) { sources = $0; choosingSource = false } close: { choosingSource = false }
    }
  }

  /// What Generate keeps on the edit: All while everything it has is ticked (so speech added later is captioned too).
  private var source: CaptionSource {
    sources.count == 2 || (!hasVoiceover && sources.contains(.video)) ? .all : sources.first ?? .all
  }
  private var sourceName: String {
    sources.count == 2 ? "All" : sources.contains(.voiceover) ? "Voiceover" : "Video"
  }

  private var options: some View {
    VStack(alignment: .leading, spacing: 16) {
      Button { choosingSource = true } label: {
        HStack {
          Text("Generate from").font(.subheadline).foregroundStyle(VA.text)
          Spacer()
          Text(sourceName).font(.subheadline).foregroundStyle(VA.dim)
          Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(VA.dim)
        }
        .frame(minHeight: 32).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Generate from")
      .accessibilityValue(sourceName)
      .accessibilityAddTraits(.isButton)
      .accessibilityIdentifier("timeline.autoCaptionsSource")
      HStack {
        Text("Spoken language").font(.subheadline).foregroundStyle(VA.text)
        Spacer()
        Picker("Spoken language", selection: $language) {
          ForEach(languages, id: \.self) { l in
            Text(Locale.current.localizedString(forIdentifier: l.identifier(.bcp47)) ?? l.identifier(.bcp47)).tag(l.identifier(.bcp47))
          }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("timeline.autoCaptionsLanguage")
      }
      if Offered.captionStyles {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
          ForEach(looks) { s in
            Button { style = s.id } label: {
              VStack(spacing: 4) {
                ZStack {
                  RoundedRectangle(cornerRadius: 8).fill(VA.bg)
                  CaptionWords(style: s, scale: 0.34).padding(.horizontal, 4)
                }
                .aspectRatio(0.75, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(style == s.id ? VA.gold : .clear, lineWidth: 2))
                Text(s.id == "classic" ? "Default" : s.name).font(.caption2).foregroundStyle(style == s.id ? VA.text : VA.dim).lineLimit(1)
              }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(s.name)
            .accessibilityAddTraits(style == s.id ? .isSelected : [])
            .accessibilityIdentifier("timeline.autoCaptionsLook." + s.id)
          }
        }
      }
      advancedOptions
    }
  }

  private func runGenerate() {
    Task {
      if await model.generateCaptions(style: style, language: language, source: source, highlight: highlight, fillers: fillers) {
        close()
      }
    }
  }

  private var advancedOptions: some View {
    VStack(spacing: 0) {
      Button { withAnimation(.easeOut(duration: 0.2)) { advanced.toggle() } } label: {
        HStack {
          Text("Advanced options").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
          Spacer()
          Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(VA.dim)
            .rotationEffect(.degrees(advanced ? 180 : 0))
        }
        .padding(.horizontal, 14).frame(minHeight: 48).contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityValue(advanced ? "Open" : "Closed")
      .accessibilityIdentifier("timeline.autoCaptionsAdvanced")
      if advanced {
        Rectangle().fill(VA.line).frame(height: 1).padding(.horizontal, 14)
        if Offered.captionStyles { option("Auto highlight", icon: "highlighter", isOn: $highlight, id: "timeline.autoCaptionsAutoHighlight") }
        option("Identify filler words", icon: "text.badge.minus", isOn: $fillers, id: "timeline.autoCaptionsFillerWords")
      }
    }
    .background(VA.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    .id("advanced")
  }

  private func option(_ title: String, icon: String, isOn: Binding<Bool>, id: String) -> some View {
    Toggle(isOn: isOn) {
      Label { Text(title).font(.subheadline).foregroundStyle(VA.text) } icon: { Image(systemName: icon).foregroundStyle(VA.text) }
    }
    .tint(VA.gold)
    .padding(.horizontal, 14).frame(minHeight: 48)
    .accessibilityIdentifier(id)
  }
}

/// Generate from's list: Video and Voiceover, each with a tick (several can be ticked), Voiceover dimmed when the edit
/// has none, and Done, dimmed with nothing ticked (a tap on it says to pick one). The X leaves it as it was.
struct CaptionSourceSheet: View {
  @State var picked: Set<CaptionSource>
  let hasVoiceover: Bool
  let done: (Set<CaptionSource>) -> Void
  let close: () -> Void
  @State private var notice = false

  var body: some View {
    VStack(spacing: 12) {
      ZStack {
        Text("Generate from").font(.headline).foregroundStyle(VA.text)
        HStack {
          Spacer()
          Button(action: close) { Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44) }
            .accessibilityLabel("Close")
            .accessibilityIdentifier("timeline.captionSourceClose")
        }
      }
      row(.video, "Video", icon: "play.rectangle", enabled: true)
      row(.voiceover, "Voiceover", icon: "mic", enabled: hasVoiceover)
      Button {
        if picked.isEmpty { withAnimation { notice = true } } else { done(picked) }
      } label: {
        Text("Done").font(.subheadline.weight(.semibold)).foregroundStyle(.black)
          .frame(maxWidth: .infinity, minHeight: 44).background(VA.gold.opacity(picked.isEmpty ? 0.45 : 1), in: RoundedRectangle(cornerRadius: 8))
      }
      .buttonStyle(.plain)
      .accessibilityValue(picked.isEmpty ? "Dimmed" : "")
      .accessibilityIdentifier("timeline.captionSourceDone")
    }
    .padding(.horizontal, 16).padding(.bottom, 12)
    .overlay(alignment: .top) {
      if notice {
        Text("Select at least 1 source to generate captions from").font(.footnote).foregroundStyle(.white).multilineTextAlignment(.center)
          .padding(.horizontal, 14).padding(.vertical, 10).background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
          .padding(.top, 4)
          .accessibilityIdentifier("timeline.captionSourceNotice")
          .task { try? await Task.sleep(for: .seconds(2)); withAnimation { notice = false } }
      }
    }
    .presentationDetents([.height(260)])
    .presentationBackground(VA.card)
    .preferredColorScheme(.dark)
  }

  private func row(_ s: CaptionSource, _ title: String, icon: String, enabled: Bool) -> some View {
    let on = enabled && picked.contains(s)
    return Button { picked.formSymmetricDifference([s]); notice = false } label: {
      HStack(spacing: 12) {
        Image(systemName: icon).font(.system(size: 17)).frame(width: 24)
        Text(title).font(.subheadline)
        Spacer()
        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 20))
          .foregroundStyle(on ? VA.gold : VA.dim.opacity(enabled ? 1 : 0.4))
      }
      .foregroundStyle(enabled ? VA.text : VA.dim.opacity(0.5))
      .padding(.horizontal, 14).frame(minHeight: 50)
      .background(VA.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(!enabled)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("timeline.captionSource." + s.rawValue)
  }
}

/// Auto captions' remembered switches (on this device, for every video).
enum AutoCaptionsOptions {
  static let highlightKey = "autoCaptions.autoHighlight"
  static let fillersKey = "autoCaptions.fillerWords"
  /// Identify filler words: Edit captions marks them.
  static var fillers: Bool { UserDefaults.standard.bool(forKey: fillersKey) }

}

/// Full browsable caption style library launched from `See all >` inside Auto captions, with `Generate` pinned at the bottom.
private struct AutoCaptionsAllStylesView: View {
  @Binding var selected: String
  let generate: () -> Void
  @State private var query = ""
  @State private var group = "All"

  private static let calmTabs = ["All", "Favorites", "Trending", "Highlight", "Boxed", "Bold", "Minimal", "Creative"]

  private var shown: [CaptionStyle] {
    let catalog = CaptionCatalog.shared
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let pool: [CaptionStyle]
    if !q.isEmpty {
      pool = catalog.styles.filter { "\($0.name) \($0.id) \($0.group)".localizedCaseInsensitiveContains(q) }
    } else if group == "All" {
      pool = catalog.styles
    } else if group == "Favorites" {
      pool = catalog.styles.filter { catalog.isFavorite($0.id) }
    } else {
      let exact = catalog.groups(for: group).flatMap(\.1)
      if !exact.isEmpty {
        pool = exact
      } else {
        pool = catalog.styles.filter {
          "\($0.name) \($0.group) \($0.id)".localizedCaseInsensitiveContains(group)
        }
      }
    }
    var seen = Set<String>()
    return pool.filter { seen.insert($0.id).inserted }
  }

  var body: some View {
    VStack(spacing: 10) {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(VA.dim)
        TextField("Search caption styles", text: $query)
          .font(.footnote).foregroundStyle(VA.text)
          .textInputAutocapitalization(.never).autocorrectionDisabled()
          .accessibilityIdentifier("timeline.autoCaptionsStyleSearch")
        if !query.isEmpty {
          Button { query = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(VA.dim) }
            .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 10).frame(height: 36)
      .background(EditorPalette.starterSurface, in: Capsule())
      .padding(.horizontal, 14).padding(.top, 8)

      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 14) {
          ForEach(Self.calmTabs, id: \.self) { tab in
            let on = group == tab
            Button { group = tab } label: {
              Text(tab)
                .font(.footnote.weight(on ? .semibold : .regular))
                .foregroundStyle(on ? VA.text : VA.dim)
                .padding(.vertical, 6)
                .overlay(alignment: .bottom) { if on { Capsule().fill(VA.gold).frame(height: 2) } }
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 14)
      }

      ScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
          ForEach(shown, id: \.id) { s in
            let on = selected == s.id
            Button { selected = s.id } label: {
              VStack(spacing: 4) {
                ZStack {
                  CaptionStylePanel.tile
                  CaptionWords(style: s, scale: 0.42).padding(.horizontal, 4)
                }
                .aspectRatio(1.1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(on ? VA.gold : .clear, lineWidth: 2))
                Text(s.name).font(.caption2).foregroundStyle(on ? VA.text : VA.dim).lineLimit(1)
              }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(s.name)
            .accessibilityAddTraits(on ? .isSelected : [])
          }
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
      }

      Button(action: generate) {
        Text("Generate").font(.subheadline.weight(.semibold)).foregroundStyle(.black)
          .frame(maxWidth: .infinity, minHeight: 44)
          .background(VA.gold, in: RoundedRectangle(cornerRadius: 8))
      }
      .buttonStyle(.plain)
      .padding(.horizontal, 16).padding(.bottom, 12)
      .accessibilityIdentifier("timeline.autoCaptionsAllStylesGenerate")
    }
    .background(VA.bg)
    .navigationTitle("Caption styles")
    .navigationBarTitleDisplayMode(.inline)
  }
}
