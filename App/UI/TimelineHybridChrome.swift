// Timeline editor helpers: the editor's palette and the tool finder sheet (a search that jumps to any tool).
import SwiftUI
import VideoAgentCore

enum EditorPalette {
  private static func adaptive(dark: UIColor, light: UIColor) -> Color {
    Color(UIColor { trait in trait.userInterfaceStyle == .light ? light : dark })
  }
  /// Adaptive surface for timeline starter rows (`+ Add audio`, `+ Add text`, `+` pill) and secondary cards.
  /// Renders `#202025` in the dark timeline editor and crisp `.white` in Light Mode screens.
  static let starterSurface = adaptive(
    dark: UIColor(red: 0x20 / 255, green: 0x20 / 255, blue: 0x25 / 255, alpha: 1),
    light: .white
  )
  /// Adaptive rounded sheet background (`#18181B` in Dark Mode, system light grouped background in Light Mode).
  static let sheetSurface = adaptive(
    dark: UIColor(red: 0x18 / 255, green: 0x18 / 255, blue: 0x1B / 255, alpha: 1),
    light: UIColor(red: 0.953, green: 0.953, blue: 0.965, alpha: 1)
  )

  static let sageFill = Color(red: 0x1F / 255, green: 0x33 / 255, blue: 0x30 / 255)
  static let sageEdge = Color(red: 0x78 / 255, green: 0xB8 / 255, blue: 0xA6 / 255)

  static let slateFill = Color(red: 0x2A / 255, green: 0x2B / 255, blue: 0x30 / 255)
  static let slateEdge = Color(red: 0x9E / 255, green: 0xA2 / 255, blue: 0xAE / 255)

  /// Soft 24pt rounded top sheet shape for bottom drawers.
  static let sheetShape = UnevenRoundedRectangle(
    topLeadingRadius: 24, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 24, style: .continuous
  )
}

/// The tool finder: a search sheet that lists the editor's tools and opens the one picked.
struct TimelineQuickFinderSheet: View {
  struct Action: Identifiable {
    let id: String
    let title: String
    let category: String
    let icon: String
    let keywords: String
    var badge: String? = nil
    let run: () -> Void
  }

  let actions: [Action]
  let close: () -> Void

  @State private var query = ""
  @FocusState private var focused: Bool

  private var filtered: [Action] {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !q.isEmpty else { return actions }
    return actions.filter {
      $0.title.lowercased().contains(q)
        || $0.category.lowercased().contains(q)
        || $0.keywords.lowercased().contains(q)
    }
  }

  var body: some View {
    NavigationStack {
      VStack(spacing: 12) {
        HStack(spacing: 8) {
          Image(systemName: "magnifyingglass").foregroundStyle(VA.dim)
          TextField("Search any tool (Mask, Stabilize, Speed…)", text: $query)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .focused($focused)
            .accessibilityIdentifier("timeline.quickFinderField")
          if !query.isEmpty {
            Button { query = "" } label: {
              Image(systemName: "xmark.circle.fill").foregroundStyle(VA.dim)
            }
            .buttonStyle(.plain)
          }
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(VA.ink.opacity(0.1), in: RoundedRectangle(cornerRadius: 11))
        .padding(.horizontal, 16)

        ScrollView {
          LazyVStack(spacing: 6) {
            if filtered.isEmpty {
              Text("No tools match “\(query)”").font(.footnote).foregroundStyle(VA.dim).padding(.top, 24)
            } else {
              ForEach(filtered) { item in
                Button {
                  close()
                  item.run()
                } label: {
                  HStack(spacing: 12) {
                    Image(systemName: item.icon)
                      .font(.system(size: 16, weight: .medium))
                      .foregroundStyle(VA.text)
                      .frame(width: 32, height: 32)
                      .background(VA.ink.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 1) {
                      Text(item.title).font(.subheadline.weight(.medium)).foregroundStyle(VA.text)
                      Text(item.category).font(.caption2).foregroundStyle(VA.dim)
                    }
                    Spacer()
                    if let badge = item.badge {
                      Text(badge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(EditorPalette.sageEdge)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(EditorPalette.sageFill, in: Capsule())
                    }
                    Image(systemName: "arrow.up.forward").font(.caption2.weight(.semibold)).foregroundStyle(VA.dim)
                  }
                  .padding(.horizontal, 12).padding(.vertical, 8)
                  .background(VA.card, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("timeline.quickFinder.\(item.id)")
              }
            }
          }
          .padding(.horizontal, 16).padding(.bottom, 20)
        }
      }
      .padding(.top, 8)
      .background(VA.bg.ignoresSafeArea())
      .navigationTitle("Tools")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
          Button("Done", action: close).fontWeight(.semibold).foregroundStyle(VA.text)
        }
      }
    }
    .presentationDetents([.medium, .large])
    .onAppear {
      if !UIAccessibility.isVoiceOverRunning {
        Task { @MainActor in focused = true }
      }
    }
  }
}
