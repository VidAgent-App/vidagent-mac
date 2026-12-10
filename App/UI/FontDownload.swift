// Settings › Fonts: where the Google fonts download (FontDownloads) got to, and a retry when files failed. The download
// itself starts on its own in the background once someone is in the app (Root), with no screen of its own.
import SwiftUI

/// Settings › Fonts: the Google fonts download, and a retry when files failed.
struct FontsRow: View {
  private var fonts: FontDownloads { .shared }
  var body: some View {
    SettingsLine("textformat", "Fonts") {
      switch fonts.state {
      case .downloading: ProgressView(value: fonts.fraction).tint(VA.gold).frame(width: 56)
      case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(VA.accent)
      case .failed: Button("Retry") { fonts.start() }.font(.footnote.weight(.bold)).foregroundStyle(VA.accent)
      case .idle:
        Button("Download \(Int((Double(fonts.bytesTotal) / 1_000_000).rounded())) MB") { fonts.start() }
          .font(.footnote.weight(.bold)).foregroundStyle(VA.accent)
      }
    }
    .accessibilityElement(children: .combine).accessibilityValue(detail)
  }

  private var detail: String {
    switch fonts.state {
    case .done: return "All \(fonts.familyCount.formatted()) fonts are on this Mac"
    case .downloading: return "Downloading \(Int(fonts.fraction * 100))% · \(fonts.familyCount.formatted()) fonts"
    case .failed(let n): return "\(n.formatted()) file\(n == 1 ? "" : "s") didn't download"
    case .idle: return "\(fonts.familyCount.formatted()) fonts, \(Int((Double(fonts.bytesTotal) / 1_000_000).rounded())) MB"
    }
  }
}
