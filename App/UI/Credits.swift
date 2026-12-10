// Settings › Credits: the licence notices that ship inside the app, each as plain text: the app's own (GNU GPL v3)
// first, then the one place the voice's model, the libraries and the fonts are credited by name.
import SwiftUI
import UIKit
import VideoAgentCore

struct CreditsView: View {
  /// Each notice: its title here, and its file in the app (App/Resources/…, at the bundle's top level) or, for what the
  /// core package carries, the name `text` reads it by.
  static let notices: [(title: String, file: String)] = [
    ("VidAgent Open", "vidagent-NOTICE"),                   // App/Resources/Licenses: the app's own licence notice
    ("Updates (Sparkle)", "sparkle-NOTICE"),                // App/Resources/Licenses: Sparkle updater framework
    ("Voice", "free-voice-NOTICE"),                         // App/Resources/FreeVoice
    ("Voice clean-up", coreVoiceEnhance),                   // the core package's Resources/VoiceEnhance
    ("Smart tracking", "edgetam-NOTICE"),                   // App/Resources/EdgeTAM
    ("Background removal edges", "edge-matte-NOTICE"),     // App/Resources/EdgeMatte
    ("Motion graphics and captions", "NOTICE"),             // App/Resources/hyperframes
    ("Fonts", "FONT-LIBRARY-NOTICE"),
    ("Title and graphics fonts", coreFonts),                // the core package's Resources/Fonts
    ("AI Edit message box", "edit-pilot-NOTICE"),           // App/Resources/EditPilot
    ("GNU General Public License v3", "gnu-gpl-3-0"),       // App/Resources/Licenses: the app's own licence, in full
    ("Apache License 2.0", "apache-license-2-0"),           // App/Resources/Licenses: the text the notices above name
  ]
  private static let coreVoiceEnhance = "core-voice-enhance", coreFonts = "core-fonts"

  static var platformNotices: [(title: String, file: String)] {
    notices
  }

  /// A notice's text, or nil when the file isn't in the app.
  static func text(_ file: String) -> String? {
    switch file {
    case coreVoiceEnhance: BundledNotices.voiceEnhance
    case coreFonts: BundledNotices.fonts
    default: Bundle.main.url(forResource: file, withExtension: "txt").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
  }

  var body: some View {
    ScrollView {
      SettingsSection {
        ForEach(Self.platformNotices, id: \.file) { notice in
          NavigationLink { CreditsText(title: notice.title, file: notice.file) } label: {
            SettingsLine("doc.plaintext", notice.title) { SettingsValue() }
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("credits.\(notice.file)")
        }
      }
      .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 30)
    }
    .background(VA.bg.ignoresSafeArea())
    .navigationTitle("Credits").navigationBarTitleDisplayMode(.inline)
  }
}

/// One notice as plain text, selectable. A text view rather than SwiftUI Text: the font notices are hundreds of KB.
private struct CreditsText: View {
  let title: String, file: String
  @State private var text = ""                             // read once, when the page opens
  var body: some View {
    PlainText(text: text)
      .task { if text.isEmpty { text = CreditsView.text(file) ?? "This notice isn't in the app." } }
      .background(VA.bg.ignoresSafeArea())
      .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
  }
}

private struct PlainText: UIViewRepresentable {
  let text: String
  func makeUIView(context: Context) -> UITextView {
    let v = UITextView()
    v.isEditable = false
    v.backgroundColor = .clear
    v.textColor = UIColor(VA.text)
    v.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(for: .monospacedSystemFont(ofSize: 12, weight: .regular))   // follows the text size setting
    v.adjustsFontForContentSizeCategory = true
    v.textContainerInset = UIEdgeInsets(top: 12, left: 14, bottom: 30, right: 14)
    v.accessibilityIdentifier = "credits.text"
    v.text = text
    return v
  }
  func updateUIView(_ v: UITextView, context: Context) { if v.text != text { v.text = text } }
}
