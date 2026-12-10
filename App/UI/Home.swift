// Pieces the window's pages share: Explore's sections, a video's card, and the Settings sheet with its sections, lines
// and switches.
import SwiftUI
import VideoAgentCore

/// Explore's sections, in the order the Mac's Explore page lists them.
enum ExploreSection: CaseIterable {
  case skills
  var title: String { "Skills" }
  @MainActor static var offered: [ExploreSection] { [.skills] }
  @MainActor static var summary: String { "Skills" }
}


/// One video as a card: its cover (else the newest version's frame, or a clip), its name, and what it holds.
struct VideoCard: View {
  let video: ProjectLibrary.Summary
  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      Color.clear
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
        .overlay {
          if let c = video.cover { CoverPicture(url: c) }
          else if let r = video.latestRender { VideoThumb(url: r, at: 1.0) }
          else if let t = video.thumb { Thumb(url: t) }
          else { ZStack { MacTheme.panelBg; Image(systemName: "film").font(.title2).foregroundStyle(VA.dim) } }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
      Text(video.title == "Untitled video" ? "New video" : video.title).font(.subheadline.weight(.semibold)).foregroundStyle(VA.text).lineLimit(1)
      Text(detail).font(.caption).foregroundStyle(VA.dim).lineLimit(1)
    }
    .contentShape(Rectangle())
  }
  private var detail: String {
    let what = video.versions > 0 ? "\(video.versions) \(video.versions == 1 ? "version" : "versions")" : video.clips == 0 ? "No media" : "\(video.clips) \(video.clips == 1 ? "clip" : "clips")"
    return "\(what) · \(video.updated.formatted(.relative(presentation: .named)))"
  }
}

/// The Settings sheet: the app's look and fonts, and the credits, one line each.
struct SettingsSheet: View {
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 22) {
          SettingsSection("App") {
            AppearanceRow()
            if FontDownloads.catalog != nil { FontsRow() }      // (only with a font catalogue to download from)
          }
          SettingsSection("Help") {
            NavigationLink { CreditsView() } label: { SettingsLine("text.book.closed", "Credits") { SettingsValue() } }   // App/UI/Credits.swift
              .buttonStyle(.plain)
              .accessibilityIdentifier("settings-credits")
          }
          Text(version).font(.caption).foregroundStyle(VA.dim).frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 18).padding(.top, 6).padding(.bottom, 30)
      }
      .scrollBounceBehavior(.basedOnSize)
      .background(VA.bg.ignoresSafeArea())
      .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
    }
    .tint(VA.accent)
  }

  private var version: String {
    let info = Bundle.main.infoDictionary
    let commit = (info?["VAGitCommit"] as? String).flatMap { $0.isEmpty ? nil : " · \($0)" } ?? ""   // the code it was built from
    return "VidAgent Open \(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))\(commit)"
  }
}

/// A group of settings lines on one card, with a small heading above and hairlines between the lines.
struct SettingsSection<Content: View>: View {
  let title: String?
  @ViewBuilder let content: Content
  init(_ title: String? = nil, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
  var body: some View {
    VStack(alignment: .leading, spacing: 7) {
      if let title { Text(title).font(.footnote.weight(.semibold)).foregroundStyle(VA.dim).padding(.leading, 14) }
      VStack(alignment: .leading, spacing: 0) {
        Group(subviews: content) { lines in
          ForEach(Array(lines.enumerated()), id: \.element.id) { i, line in
            if i > 0 { Rectangle().fill(VA.ink.opacity(0.08)).frame(height: 0.5).padding(.leading, 50) }
            line.frame(maxWidth: .infinity, alignment: .leading)
          }
        }
      }
      .background(VA.ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
    }
  }
}

/// One line of a Settings group: an icon, a title, and what goes on the right (a value, a button, a chevron).
struct SettingsLine<Trailing: View>: View {
  let icon: String
  let title: String
  var tint: Color
  var iconFont: Font
  let trailing: Trailing
  init(_ icon: String, _ title: String, tint: Color = VA.dim, iconFont: Font = .body.weight(.medium),
       @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
    self.icon = icon; self.title = title; self.tint = tint; self.iconFont = iconFont; self.trailing = trailing()
  }
  @Environment(\.dynamicTypeSize) private var typeSize
  var body: some View {
    Group {
      if typeSize.isAccessibilitySize {   // the largest text: the value goes under the title, so no word breaks
        VStack(alignment: .leading, spacing: 6) {
          HStack(spacing: 12) {
            Image(systemName: icon).font(iconFont).foregroundStyle(tint).frame(width: 24)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
          }
          trailing.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 8)
      } else {
        HStack(spacing: 12) {
          Image(systemName: icon).font(iconFont).foregroundStyle(tint).frame(width: 24)
          Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
          Spacer(minLength: 8)
          trailing
        }
      }
    }
    .padding(.horizontal, 14).frame(minHeight: 48).contentShape(Rectangle())
  }
}

/// The grey value at the end of a Settings line, then a chevron (or an arrow, for a web page).
struct SettingsValue: View {
  var text: String? = nil
  var link = false
  var body: some View {
    HStack(spacing: 6) {
      if let text { Text(text).font(.subheadline).foregroundStyle(VA.dim).lineLimit(1) }
      Image(systemName: link ? "arrow.up.right" : "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(VA.dim)
    }
  }
}

/// An on/off line of a Settings group.
struct SettingsToggle: View {
  let icon: String
  let title: String
  @Binding var isOn: Bool
  var id: String? = nil
  init(_ icon: String, _ title: String, isOn: Binding<Bool>, id: String? = nil) {
    self.icon = icon; self.title = title; self._isOn = isOn; self.id = id
  }
  var body: some View {
    // Laid out by hand rather than by Toggle: on the Mac a Toggle sizes to its label and switch and sits in the middle
    // of the card. Here the icon and title start at the left, like every other line, and the switch is at the right.
    HStack(spacing: 12) {
      Image(systemName: icon).font(.body.weight(.medium)).foregroundStyle(VA.dim).frame(width: 24)
      Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
      Spacer(minLength: 8)
      Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch)
        .tint(VA.gold).accessibilityIdentifier(id ?? title)
    }
    .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
  }
}

/// Settings › Appearance: System (follows the device), Light or Dark.
struct AppearanceRow: View {
  @AppStorage(Appearance.key) private var appearance = Appearance.system
  var body: some View {
    SettingsLine("circle.lefthalf.filled", "Appearance") {
      Picker("Appearance", selection: $appearance) {
        ForEach(Appearance.allCases) { Text($0.title).tag($0) }
      }
      .pickerStyle(.menu).labelsHidden().tint(VA.dim)
    }
    .onChange(of: appearance) { _, a in Appearance.apply(a) }
  }
}

