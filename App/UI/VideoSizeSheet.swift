// Plan › Size and quality: the video's shape (a ratio or a custom size) and how sharp it renders. The shape is the one
// a new video's first edit takes; a video that already has an edit changes shape in the timeline editor (Aspect ratio),
// which writes it back here. Quality only changes the render, so it just re-renders. 3:4 is a tile here too. It's kept
// as the custom size 1080 × 1440, which is what the editor's change of shape writes for a shape this list has no name for.
import SwiftUI

struct VideoSizeSheet: View {
  let store: ProjectStore
  @Environment(\.dismiss) private var dismiss
  @State private var s = ProjectStore.VideoSettings()
  @State private var loaded = false
  /// The 3:4 tile is the one picked (the custom size 1080 × 1440, not typed in by hand).
  @State private var threeFour = false
  /// The custom width and height from before the 3:4 tile was tapped: back when another tile is.
  @State private var typed: (w: Int, h: Int)?
  static let threeFourSize = (w: 1080, h: 1440)
  /// The tiles, 3:4 after 4:5.
  static let tiles = ProjectStore.VideoSettings.ratios.flatMap { $0 == "4:5" ? [$0, "3:4"] : [$0] }

  /// A new shape for a video that already has an edit: the edit keeps its own until it's changed in the editor
  private var shapeNeedsEditor: Bool {
    let o = store.settings
    return store.hasEdit && (s.ratio != o.ratio || (s.isCustom && s.size != o.size))
  }

  var body: some View {
    NavigationStack {
      Form {
        Section {
          HStack(spacing: 6) { ForEach(Self.tiles, id: \.self) { r in ratioTile(r) } }
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
        } header: { Text("Size") } footer: { Text(Self.ratioUse(threeFour ? "3:4" : s.ratio)) }
        if s.isCustom, !threeFour {
          Section {
            HStack {
              TextField("Width", value: $s.customWidth, format: .number.grouping(.never)).multilineTextAlignment(.center)
              Text("×").foregroundStyle(VA.dim)
              TextField("Height", value: $s.customHeight, format: .number.grouping(.never)).multilineTextAlignment(.center)
              Text("px").foregroundStyle(VA.dim)
            }
          } footer: { Text("Width × height in pixels, 240 to 4096 each. Renders at exactly this size.") }
        }
        if !s.isCustom { Section("Quality") {
          ForEach(ProjectStore.Quality.allCases) { q in
            Button { s.quality = q.rawValue } label: {
              HStack {
                VStack(alignment: .leading, spacing: 2) {
                  Text(q.title).foregroundStyle(VA.text)
                  Text(q.detail).font(.footnote).foregroundStyle(VA.dim)
                }
                Spacer()
                if s.quality == q.rawValue { Image(systemName: "checkmark").foregroundStyle(VA.accent).fontWeight(.semibold) }
              }
            }
            .accessibilityIdentifier("quality-\(q.rawValue)")
          }
        } }
        if shapeNeedsEditor {
          Section {
            Text("This video already has an edit: change its shape in the timeline editor, under Aspect ratio.")
              .font(.footnote).foregroundStyle(VA.dim)
          }
        }
      }
      .scrollContentBackground(.hidden)
      .background(VA.bg.ignoresSafeArea())
      .navigationTitle("Size and quality").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { save() }.fontWeight(.semibold).tint(VA.gold)
        }
      }
    }
    .onAppear {
      guard !loaded else { return }
      loaded = true; s = store.settings
      threeFour = s.isThreeFour
    }
  }

  private func ratioTile(_ r: String) -> some View {
    let parts = r.split(separator: ":").compactMap { Double($0) }
    let custom = r == "custom", tall = r == "3:4"
    let (w, h) = custom ? (Double(max(s.customWidth, 1)), Double(max(s.customHeight, 1))) : (parts.first ?? 9, parts.last ?? 16)
    let k = 30 / max(w, h)
    let on = tall ? threeFour : s.ratio == r && !(custom && threeFour)
    return Button {
      if tall, !threeFour { typed = (s.customWidth, s.customHeight) }
      if !tall, threeFour, let typed { s.customWidth = typed.w; s.customHeight = typed.h }
      threeFour = tall
      if tall { s.ratio = "custom"; s.customWidth = Self.threeFourSize.w; s.customHeight = Self.threeFourSize.h } else { s.ratio = r }
    } label: {
      VStack(spacing: 8) {
        RoundedRectangle(cornerRadius: 4)
          .strokeBorder(on ? VA.gold : VA.ink.opacity(0.5), style: StrokeStyle(lineWidth: 2, dash: custom ? [4, 3] : []))
          .frame(width: max(w * k, 8), height: max(h * k, 8)).frame(height: 32)
        Text(custom ? "Custom" : r).font(.caption.weight(.semibold)).foregroundStyle(on ? VA.text : VA.dim).lineLimit(1).minimumScaleFactor(0.8)
      }
      .frame(maxWidth: .infinity).padding(.vertical, 12)
      .background(on ? VA.ink.opacity(0.12) : VA.card, in: RoundedRectangle(cornerRadius: 14))
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier("ratio-\(r)")
  }

  static func ratioUse(_ r: String) -> String {
    switch r {
    case "4:5": "Instagram and Facebook feed posts."
    case "3:4": "Tall, for feed posts."
    case "1:1": "Square, for feeds."
    case "16:9": "Landscape, for YouTube."
    case "custom": "Any width and height, in pixels."
    default: "Vertical, for Reels, TikTok and Shorts."
    }
  }

  private func save() {
    let qualityChanged = s.quality != store.settings.quality
    // encoders want even sizes in a sane range
    s.customWidth = min(max(s.customWidth, 240), 4096) / 2 * 2
    s.customHeight = min(max(s.customHeight, 240), 4096) / 2 * 2
    // only what this sheet shows: anything else may have changed in Plan while it was open
    store.settings.ratio = s.ratio; store.settings.customWidth = s.customWidth; store.settings.customHeight = s.customHeight
    store.settings.shapePicked = true      // (a new video keeps it rather than taking its first item's shape)
    store.settings.quality = s.quality
    if !s.isCustom { store.settings.qualityPicked = true; store.settings.qualityAutoMatched = nil }
    store.saveMeta()
    dismiss()
    if qualityChanged && store.hasEdit { Task { await Exporter.shared.renderLatest(store) } }
  }
}

extension ProjectStore.VideoSettings {
  /// Whether the video is 3:4: the custom size the 3:4 tile and the editor's Aspect ratio both write.
  var isThreeFour: Bool { isCustom && size == VideoSizeSheet.threeFourSize }
}
