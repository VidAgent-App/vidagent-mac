// Filters › Presets: the first tab of a clip's Filters panel and of an adjustment block's. Empty, a line
// saying what it's for; Save as preset, lit once anything in Adjust is off its rest, keeps the Adjust values as "Preset
// 1", "Preset 2"…. Tiles: None, then the presets; a tap puts the preset's values on live, one undo step, and None puts
// back what was there before the first preset went on (TimelineEditorModel.presetNone). Right-click a tile to rename or
// delete it. Free and on this device (AdjustPresets).
import SwiftUI
import VideoAgentCore

struct AdjustPresetControls: View {
  /// What's adjusted now (the clip's, or the block's).
  let values: [String: Double]
  let maps: [String: [String: [Double]]]
  /// Puts these Adjust values on (the clip's or the block's), one undo step.
  let apply: (_ values: [String: Double], _ maps: [String: [String: [Double]]]) -> Void
  /// None: what was there before the first preset went on since the tab opened.
  let none: () -> Void
  /// The tab closed: None has nothing more to put back.
  let done: () -> Void
  /// A short message over the picture.
  let say: (String) -> Void
  @State private var presets = AdjustPresets.shared
  @State private var renaming: AdjustPresets.Preset?
  @State private var newName = ""

  private var canSave: Bool { AdjustPresets.adjusted(values, maps: maps) }

  var body: some View {
    let picked = presets.matching(values: values, maps: Self.saved(maps))
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Spacer()
        Button {
          let p = presets.save(values: AdjustPresets.trimmed(values), maps: Self.saved(maps))
          say("Saved as \(p.name)")
        } label: {
          Label("Save as preset", systemImage: "plus").font(.footnote.weight(.semibold))
            .foregroundStyle(canSave ? VA.text : VA.dim).frame(minHeight: 36)
        }
        .buttonStyle(.plain)
        .disabled(!canSave)
        .accessibilityIdentifier("timeline.presets.save")
      }
      .padding(.horizontal, 16)
      if presets.list.isEmpty {
        VStack(spacing: 8) {
          Image(systemName: "shippingbox").font(.system(size: 26)).foregroundStyle(VA.dim)
          Text("Save your Adjust settings as a preset to use them again on any clip.")
            .font(.footnote).foregroundStyle(VA.dim).multilineTextAlignment(.center)
            .accessibilityIdentifier("timeline.presets.empty")
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 32).padding(.top, 6)
      } else {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(alignment: .top, spacing: 12) {
            tile(name: "None", icon: "circle.slash", on: picked == nil, id: "timeline.presets.none", tap: none)
            ForEach(Array(presets.list.enumerated()), id: \.element.id) { n, p in
              tile(name: p.name, icon: "slider.horizontal.3", on: picked?.id == p.id, id: "timeline.presets.\(n + 1)") {
                apply(p.values, Self.kept(p.maps, from: maps))
              }
              .contextMenu {
                Button { newName = p.name; renaming = p } label: { Label("Rename", systemImage: "pencil") }
                Button(role: .destructive) { presets.remove(p.id) } label: { Label("Delete", systemImage: "trash") }
              }
            }
          }
          .padding(.horizontal, 16)
        }
        Text("Right-click a preset to rename or delete it").font(.caption2).foregroundStyle(VA.dim)
          .frame(maxWidth: .infinity).padding(.top, 2)
      }
    }
    .padding(.top, 10)
    .onDisappear(perform: done)
    .alert("Rename preset", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
      TextField("Name", text: $newName).accessibilityIdentifier("timeline.presets.renameField")
      Button("Cancel", role: .cancel) { renaming = nil }
      Button("Save") { if let r = renaming { presets.rename(r.id, to: newName) }; renaming = nil }
    }
  }

  private func tile(name: String, icon: String, on: Bool, id: String, tap: @escaping () -> Void) -> some View {
    Button(action: tap) {
      VStack(spacing: 6) {
        Image(systemName: icon).font(.system(size: 20)).foregroundStyle(on ? VA.gold : VA.text)
          .frame(width: 58, height: 58)
          .background(VA.bg, in: RoundedRectangle(cornerRadius: 8))
          .overlay { RoundedRectangle(cornerRadius: 8).stroke(on ? VA.text : VA.line, lineWidth: on ? 2 : 1) }
        Text(name).font(.caption2).foregroundStyle(VA.text).lineLimit(1).frame(width: 64)
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(name)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier(id)
  }

  /// The maps a preset keeps: not Smart's findings (about one clip's own footage).
  static func saved(_ maps: [String: [String: [Double]]]) -> [String: [String: [Double]]] { maps.filter { $0.key != "smart" } }
  /// A preset's maps put on a clip, its own Smart findings kept.
  static func kept(_ preset: [String: [String: [Double]]], from current: [String: [String: [Double]]]) -> [String: [String: [Double]]] {
    var m = preset
    if let smart = current["smart"] { m["smart"] = smart }
    return m
  }
}

/// The small dot on the Presets tab while another tab is open.
struct PresetsDot: View {
  var body: some View {
    Circle().fill(VA.gold).frame(width: 6, height: 6).offset(x: 7, y: 2).accessibilityHidden(true)
  }
}
