import SwiftUI
import VideoAgentCore

/// The language a video is spoken in: the import's analysis writes its media down in it (AnalysisRunner.options reads
/// settings.speechLanguage), so captions, cuts and the AI's reading follow what was really said. nil is English (US),
/// Transcriber.defaultLocale. Media already added keeps the words it was read with: the language applies to what's
/// added after it's set.
struct SpeechLanguageMenu: View {
  @Binding var id: String?
  @State private var languages: [Locale] = []
  private var fallback: String { Transcriber.defaultLocale.identifier(.bcp47) }
  private var current: String { id ?? fallback }

  var body: some View {
    Menu {
      Picker("Speech language", selection: Binding(get: { current }, set: { id = $0 == fallback ? nil : $0 })) {
        ForEach(languages.isEmpty ? [Transcriber.defaultLocale] : languages, id: \.self) { l in
          Text(Self.name(l.identifier(.bcp47))).tag(l.identifier(.bcp47))
        }
      }
    } label: {
      HStack(spacing: 6) {
        Text(Self.name(current)).lineLimit(1)
        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
      }
      .font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
      .padding(.horizontal, 12).padding(.vertical, 8).background(VA.ink.opacity(0.06), in: Capsule())
    }
    .accessibilityIdentifier("speech-language")
    .task { languages = await Transcriber.languages() }      // the ones this device writes down on its own
  }

  /// "English (United States)" for "en-US", in the person's own language.
  static func name(_ id: String) -> String { Locale.current.localizedString(forIdentifier: id) ?? id }
}
