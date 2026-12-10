// The Plan tab (beside Media and Rendered): what the video should be. At the top, always: your media, what it's about
// (the prompt) and the caption style, as a preview. Under More options, folded at first and remembered: size and
// quality, the language it's spoken in, the creative brief with inspiration clips, and the effects you mean to use.
import SwiftUI
import VideoAgentCore
import GameController
import ObjectiveC

struct PlanTab: View {
  let store: ProjectStore
  @Binding var source: MediaSource?
  let showMedia: () -> Void
  @AppStorage(Self.saved("planCollapsedSections")) private var collapsedSections = ""
  @State private var prompt = ""
  @State private var pickingCaptions = false
  @State private var pickingSize = false
  /// More options: size and quality, speech language, about this video, effects (folded at first).
  @AppStorage(Self.saved("planMoreOpen")) private var moreOpen = false
  /// The prompt's text view reports focus through its native control.
  @State private var promptEditing = false
  @FocusState private var promptFocused: Bool

  /// Where the Plan remembers a setting: a debug build's UI test run keeps its own, apart from the person's.
  static func saved(_ key: String) -> String {
    #if DEBUG
    if let id = ProjectLibrary.uiTestLibraryID { return "uiTest" + key.prefix(1).uppercased() + key.dropFirst() + ".\(id.uuidString)" }
    #endif
    return key
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      // what it's made from, what it's about, the look. The rest folds under More options.
      heading("Your media")
      card {
        if store.clips.isEmpty {
          // nothing added yet: a gold Add media, straight to the camera, Photos or Files
          HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 10).fill(VA.bg).frame(width: 50, height: 62)
              .overlay { Image(systemName: "film.stack").font(.title3).foregroundStyle(VA.dim) }
            VStack(alignment: .leading, spacing: 2) {
              Text("No media yet").font(.headline).foregroundStyle(VA.text)
              Text("Add videos, photos or a recording").font(.subheadline).foregroundStyle(VA.dim).lineLimit(2)
            }
            Spacer(minLength: 8)
            AddMediaMenu(choose: { source = $0 }) {
              Label("Add media", systemImage: "plus.circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(.black)
                .lineLimit(1).fixedSize()
                .padding(.horizontal, 14).padding(.vertical, 10).background(VA.gold, in: Capsule())
            }
            .accessibilityIdentifier("plan-add-media")
          }
          .padding(14)
        } else {
          Button(action: showMedia) {
            HStack(spacing: 14) {
              Color.clear.frame(width: 50, height: 62)
                .overlay { if let c = store.clips.first { MediaThumb(url: c.file) } }
                .clipShape(RoundedRectangle(cornerRadius: 10))
              VStack(alignment: .leading, spacing: 2) {
                Text(mediaTitle).font(.headline).foregroundStyle(VA.text)
                Text(mediaDetail).font(.subheadline).foregroundStyle(VA.dim)
              }
              Spacer()
              Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(VA.dim)
            }
            .padding(14).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
      heading("What's it about?")
      card {
          VStack(alignment: .leading, spacing: 4) {
          promptEditor.frame(minHeight: 70, alignment: .topLeading)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
      }
      moreOptions
      if moreOpen {
        VStack(alignment: .leading, spacing: 0) {
        step("Size and quality", icon: "aspectratio") {
          Button { pickingSize = true } label: {
            HStack(spacing: 14) {
              RoundedRectangle(cornerRadius: 10).fill(VA.bg).frame(width: 50, height: 50)
                .overlay { sizeShape }
              VStack(alignment: .leading, spacing: 2) {
                Text(sizeTitle).font(.headline).foregroundStyle(VA.text)
                Text(store.settings.isThreeFour ? VideoSizeSheet.ratioUse("3:4") : store.settings.isCustom ? "Custom size, in pixels" : VideoSizeSheet.ratioUse(store.settings.ratio))
                  .font(.subheadline).foregroundStyle(VA.dim).lineLimit(2)
              }
              Spacer()
              Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(VA.dim)
            }
            .padding(14).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("plan-size")
        }
        step("Speech language", icon: "waveform") {
          HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
              Text("Spoken in").font(.headline).foregroundStyle(VA.text)
              Text("Captions and cuts follow it. Applies to media you add from now on.").font(.subheadline).foregroundStyle(VA.dim).lineLimit(2)
            }
            Spacer()
            SpeechLanguageMenu(id: Binding(get: { store.settings.speechLanguage }, set: { store.settings.speechLanguage = $0; store.saveMeta() }))
          }
          .padding(14)
        }
        step("About this video", icon: "text.alignleft", last: true) {
          PlanInspirationSection(store: store)
        }
        }
        .padding(.top, 14)
        .transition(.opacity.combined(with: .move(edge: .top)))
      }
    }
    .onAppear { prompt = store.settings.prompt }
    .onDisappear(perform: savePrompt)
    .onChange(of: store.settings.prompt) { _, v in
      // Keep the person's in-progress typing when an outside edit arrives.
      let next = PlanPromptEditing.promptAfterExternalSave(editing: promptEditing || promptFocused, current: prompt, incoming: v)
      if next != prompt { prompt = next }
    }
    .sheet(isPresented: $pickingSize) { VideoSizeSheet(store: store).macSheet() }
    .sheet(isPresented: $pickingCaptions) {
      CaptionPicker(current: store.settings.wordCaptions ? store.settings.captionStyle : nil, choose: pickCaptions)
        .presentationDetents([.large])
        .macSheet(big: true)
    }
  }

  // MARK: pieces

  /// "9:16 · 1080p", or the custom size in pixels
  private var sizeTitle: String {
    let s = store.settings
    return s.isThreeFour ? "3:4 · \(s.size.w) × \(s.size.h) px" : s.isCustom ? "\(s.size.w) × \(s.size.h) px" : "\(s.ratio) · \(store.quality.title)"
  }
  /// The video's shape, drawn small
  private var sizeShape: some View {
    let (w, h) = (Double(max(store.settings.size.w, 1)), Double(max(store.settings.size.h, 1)))
    let k = 30 / max(w, h)
    return RoundedRectangle(cornerRadius: 3).strokeBorder(VA.text.opacity(0.8), lineWidth: 2)
      .frame(width: max(w * k, 8), height: max(h * k, 8))
  }
  /// The caption style's name, and that it's been changed.
  private var captionStyleLine: String {
    guard store.settings.wordCaptions else { return "None" }
    let name = CaptionStyle.named(store.settings.captionStyle).name
    return store.settings.captionLook == nil ? name : "\(name), edited"
  }
  private func pickCaptions(_ id: String?) {
    store.settings.wordCaptions = id != nil
    if let id { store.settings.pickCaptionStyle(id) }
    store.saveMeta()
  }

  private var mediaTitle: String {
    let v = store.clips.filter { $0.kind == .video }.count, ph = store.clips.filter { $0.kind == .photo }.count, a = store.clips.filter { $0.kind == .audio }.count
    let parts = [(v, "video"), (ph, "photo"), (a, "recording")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
    return parts.isEmpty ? "No media yet" : parts.joined(separator: ", ")
  }
  private var mediaDetail: String {
    let secs = store.clips.compactMap { store.analysis(for: $0.id)?.duration }.reduce(0, +)
    return store.clips.isEmpty ? "Add videos, photos or a recording" : (secs > 0 ? MediaLength.time(secs) : "Getting ready…")
  }

  /// A section's title over its card, centered.
  private func heading(_ title: String) -> some View {
    Text(title).font(.title2.bold()).foregroundStyle(VA.text).frame(maxWidth: .infinity).padding(.top, 22).padding(.bottom, 12)
  }
  private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    content().frame(maxWidth: .infinity, alignment: .leading).background(VA.card, in: RoundedRectangle(cornerRadius: 18))
  }

  /// The fold over today's sections, with what's set in them in a line.
  private var moreOptions: some View {
    Button { withAnimation(.easeInOut(duration: 0.25)) { moreOpen.toggle() } } label: {
      HStack(spacing: 14) {
        Image(systemName: "slider.horizontal.3").font(.title3.weight(.semibold)).foregroundStyle(.black)
          .frame(width: 50, height: 50).background(VA.gold, in: RoundedRectangle(cornerRadius: 12))
        VStack(alignment: .leading, spacing: 2) {
          Text("More options").font(.headline).foregroundStyle(VA.text)
          Text(moreSummary).font(.subheadline).foregroundStyle(VA.dim).lineLimit(2)
        }
        Spacer()
        Image(systemName: moreOpen ? "chevron.up" : "chevron.down").font(.footnote.weight(.bold)).foregroundStyle(VA.accent)
      }
      .padding(14).contentShape(Rectangle())
      .background(VA.card, in: RoundedRectangle(cornerRadius: 18))
      .overlay {
        RoundedRectangle(cornerRadius: 18).strokeBorder(VA.gold.opacity(moreOpen ? 0.7 : 0.35), lineWidth: 1.5)
      }
    }
    .buttonStyle(.plain)
    .padding(.top, 26)
    .accessibilityIdentifier("plan-more-options")
    .accessibilityValue(moreOpen ? "Expanded" : "Collapsed")
  }
  private var moreSummary: String {
    var parts = [sizeTitle]
    if let lang = store.settings.speechLanguage, lang != "en-US" { parts.append(Locale.current.localizedString(forIdentifier: lang) ?? lang) }
    if !store.settings.inspiration.isEmpty { parts.append("\(store.settings.inspiration.count) inspiration") }
    if !store.settings.effects.isEmpty { parts.append("\(store.settings.effects.count) effect\(store.settings.effects.count == 1 ? "" : "s")") }
    return parts.joined(separator: " · ")
  }

  private func step<Content: View>(_ title: String, icon: String, last: Bool = false, @ViewBuilder _ content: () -> Content) -> some View {
    let collapsible = ["Size and quality", "About this video", "Effects"].contains(title)
    let collapsed = Set(collapsedSections.split(separator: "|").map(String.init))
    let expanded = !collapsible || !collapsed.contains(title)
    return VStack(alignment: .leading, spacing: 10) {
      if collapsible {
        Button {
          var next = collapsed
          if expanded { next.insert(title) } else { next.remove(title) }
          withAnimation(.easeInOut(duration: 0.2)) { collapsedSections = next.sorted().joined(separator: "|") }
        } label: {
          HStack {
            Label(title, systemImage: icon)
            Spacer()
            Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.footnote.weight(.semibold))
          }
          .font(.title3).foregroundStyle(VA.text.opacity(0.9))
          .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("plan-section-" + title)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .accessibilityHint(expanded ? "Collapse section" : "Expand section")
      } else {
        Label { Text(title).font(.title3).foregroundStyle(VA.text.opacity(0.9)) } icon: { Image(systemName: icon).foregroundStyle(VA.dim) }
      }
      if expanded {
        HStack(alignment: .top, spacing: 14) {
          Rectangle().fill(last ? .clear : VA.ink.opacity(0.18)).frame(width: 2).padding(.leading, 9)
          content().background(VA.card, in: RoundedRectangle(cornerRadius: 18))
        }
      }
    }
    .padding(.bottom, 14)
  }

  private func savePrompt() {
    store.updatePrompt(prompt)
  }

  /// The prompt keeps several lines: Return finishes, Shift+Return inserts a line.
  @ViewBuilder private var promptEditor: some View {
    MacPlanPromptField(text: $prompt, editing: $promptEditing)
      .onChange(of: promptEditing) { _, on in if !on { savePrompt() } }
  }

}

/// The plan prompt. SwiftUI's vertical `TextField` is a text view SwiftUI only leaves editable while its
/// focus flag is set. Blurring saves the prompt, which writes `store.settings`; the Plan tab reads those settings, so
/// the save updates the field in the same turn it resigns. That replacement leaves the text view non-editable, and the
/// next click cannot type or delete. Return still means Done. Shift+Return inserts a line and does not resign.
private struct MacPlanPromptField: View {
  @Binding var text: String
  @Binding var editing: Bool
  private static let placeholder = "What should this video be? AI Edit reads this when you ask it to edit."

  var body: some View {
    ZStack(alignment: .topLeading) {
      if text.isEmpty {
        Text(Self.placeholder).font(.subheadline).foregroundStyle(VA.dim).allowsHitTesting(false)
      }
      Editor(text: $text, editing: $editing)
    }
  }

  private struct Editor: UIViewRepresentable {
    @Binding var text: String
    @Binding var editing: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PlanPromptTextView {
      let tv = PlanPromptTextView()
      tv.delegate = context.coordinator
      tv.backgroundColor = .clear
      tv.textContainerInset = .zero
      tv.textContainer.lineFragmentPadding = 0
      tv.adjustsFontForContentSizeCategory = true
      tv.isScrollEnabled = false
      tv.accessibilityLabel = "Prompt"
      tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
      tv.setContentHuggingPriority(.defaultLow, for: .horizontal)
      style(tv)
      tv.text = text
      return tv
    }

    func updateUIView(_ tv: PlanPromptTextView, context: Context) {
      context.coordinator.parent = self
      tv.isEditable = true
      tv.isSelectable = true
      style(tv)
      // Don't replace the string while the person is typing: that drops the insertion point and, on the way out
      // of the field, is what made the next click dead.
      if PlanPromptEditing.shouldAssignText(isFirstResponder: tv.isFirstResponder, hasMarkedText: tv.markedTextRange != nil, current: tv.text ?? "", incoming: text) {
        tv.text = text
      }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PlanPromptTextView, context: Context) -> CGSize? {
      let width = proposal.width ?? uiView.bounds.width
      guard width > 0 else { return nil }
      let fit = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
      let line = uiView.font?.lineHeight ?? 18
      let maxH = line * 5
      let height = min(max(ceil(fit.height), ceil(line)), ceil(maxH))
      let scroll = fit.height > maxH + 0.5
      if uiView.isScrollEnabled != scroll { uiView.isScrollEnabled = scroll }
      return CGSize(width: width, height: height)
    }

    private func style(_ tv: UITextView) {
      tv.font = .preferredFont(forTextStyle: .subheadline)
      let dark = tv.traitCollection.userInterfaceStyle != .light
      let base = dark ? UIColor.white : UIColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 1)
      tv.textColor = base.withAlphaComponent(0.85)
      tv.tintColor = UIColor(red: 1, green: 0.77, blue: 0, alpha: 1)
    }

    final class Coordinator: NSObject, UITextViewDelegate {
      var parent: Editor
      init(_ parent: Editor) { self.parent = parent }

      func textViewDidChange(_ textView: UITextView) { parent.text = textView.text ?? "" }
      func textViewDidBeginEditing(_ textView: UITextView) { parent.editing = true }
      func textViewDidEndEditing(_ textView: UITextView) {
        parent.text = textView.text ?? ""
        parent.editing = false
      }

      func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        let held = PlanPromptEditing.shiftHeld(press: (textView as? PlanPromptTextView)?.shiftHeld == true, system: MacShift.down)
        guard !PlanPromptEditing.insertsNewline(replacement: text, shiftHeld: held) else { return true }
        DispatchQueue.main.async { textView.resignFirstResponder() }
        return false
      }
    }
  }
}

/// Stays editable after it resigns. SwiftUI's field does not: a click brings it forward with editing left off.
private final class PlanPromptTextView: UITextView {
  var shiftHeld = false
  override var canBecomeFirstResponder: Bool { isUserInteractionEnabled }
  override func becomeFirstResponder() -> Bool {
    isEditable = true
    isSelectable = true
    return super.becomeFirstResponder()
  }
  override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    // Remember Shift before the text system asks whether Return may insert a line. Resigning here
    // would run before that check, so Shift+Return would close the field instead of breaking the line.
    let ret = presses.contains { $0.key?.keyCode == .keyboardReturn || $0.key?.keyCode == .keypadEnter }
    if ret { shiftHeld = PlanPromptEditing.shiftHeld(press: event?.modifierFlags.contains(.shift) == true, system: MacShift.down) }
    super.pressesBegan(presses, with: event)
  }
  override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    super.pressesEnded(presses, with: event)
    shiftHeld = false
  }
}

/// Shift, checked where the text view asks whether Return may insert a line.
private enum MacShift {
  static var down: Bool {
    if let flags = eventFlags { return flags & (1 << 17) != 0 }
    guard let k = GCKeyboard.coalesced?.keyboardInput else { return false }
    return k.button(forKeyCode: .leftShift)?.isPressed == true || k.button(forKeyCode: .rightShift)?.isPressed == true
  }
  /// `NSEvent.modifierFlags` (AppKit isn't imported in a Catalyst app). Shift is bit 17.
  private static var eventFlags: UInt? {
    guard let cls = NSClassFromString("NSEvent") else { return nil }
    let sel = NSSelectorFromString("modifierFlags")
    guard let method = class_getClassMethod(cls, sel) else { return nil }
    typealias Fn = @convention(c) (AnyClass, Selector) -> UInt
    return unsafeBitCast(method_getImplementation(method), to: Fn.self)(cls, sel)
  }
}

struct CaptionPicker: View {
  let current: String?
  let choose: (String?) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var picked: String?? = .none                 // .none = untouched, .some(nil) = None
  @State private var filter = "All"
  @State private var query = ""

  private var selection: String? { picked ?? current }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          if groups.isEmpty { ExploreNoResults(what: "caption styles") }
          ForEach(groups, id: \.0) { group, styles in
            Text(group).font(.headline).foregroundStyle(VA.text).padding(.top, 4)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
              if query.isEmpty && filter == "All" && group == CaptionCatalog.shared.groups.first?.0 { noneTile }
              ForEach(styles) { s in tile(s) }
            }
          }
        }
        .padding(16)
      }
      .safeAreaInset(edge: .top) {
        VStack(spacing: 8) {
          ExploreSearchField(text: $query, prompt: "Search caption styles").padding(.horizontal, 16)
          CaptionFilterBar(selection: $filter)
        }.padding(.vertical, 8).background(VA.bg)
      }
      .safeAreaInset(edge: .bottom) {
        HStack(spacing: 10) {
          Button { if let id = selection { CaptionCatalog.shared.recordRecent(id) }; choose(selection); dismiss() } label: {
            Text(selection.map { "Select \(CaptionStyle.named($0).name)" } ?? "No captions")
              .font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity).padding(.vertical, 15)
              .background(VA.gold, in: RoundedRectangle(cornerRadius: 16))
          }
        }
        .padding(.horizontal, 16).padding(.bottom, 8).background(VA.bg)
      }
      .background(VA.bg.ignoresSafeArea())
      .navigationTitle("Caption style").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.tint(VA.accent) } }
    }
  }

  private var groups: [(String, [CaptionStyle])] {
    CaptionCatalog.shared.groups(for: filter).compactMap { name, styles in
      let found = styles.filter { ExploreSearch.matches(query, [$0.name, $0.group, $0.font]) }
      return found.isEmpty ? nil : (name, found)
    }
  }

  private var noneTile: some View {
    Button { picked = .some(nil) } label: {
      VStack(spacing: 6) {
        RoundedRectangle(cornerRadius: 12).fill(VA.card).aspectRatio(1, contentMode: .fit)
          .overlay { Image(systemName: "nosign").font(.title2).foregroundStyle(VA.dim) }
          .overlay { if selection == nil { RoundedRectangle(cornerRadius: 12).strokeBorder(VA.gold, lineWidth: 2.5) } }
        Text("None").font(.caption.weight(.semibold)).foregroundStyle(selection == nil ? VA.text : VA.dim)
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private func tile(_ s: CaptionStyle) -> some View {
    let fav = CaptionCatalog.shared.isFavorite(s.id)
    return ZStack(alignment: .topTrailing) {
      Button { picked = .some(s.id) } label: {
        VStack(spacing: 6) {
          Color.clear.aspectRatio(1, contentMode: .fit)
            .overlay { ZStack { VA.card; CaptionWords(style: s, scale: 0.55) } }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay { if selection == s.id { RoundedRectangle(cornerRadius: 12).strokeBorder(VA.gold, lineWidth: 2.5) } }
          Text(s.name).font(.caption.weight(.semibold)).foregroundStyle(selection == s.id ? VA.text : VA.dim).lineLimit(1)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      Button { CaptionCatalog.shared.toggleFavorite(s.id) } label: {
        Image(systemName: fav ? "star.fill" : "star")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(fav ? VA.gold : .white.opacity(0.6))
          .padding(5)
          .background(Color.black.opacity(0.4), in: Circle())
      }
      .buttonStyle(.plain)
      .padding(6)
      .accessibilityLabel(fav ? "Remove \(s.name) from Favorites" : "Add \(s.name) to Favorites")
    }
  }
}
