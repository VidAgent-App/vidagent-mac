// Text's Presets: "Save as preset" over a four-across grid of saved looks, None first; a tap applies the look as one undo
// step. Kept on this device, with a name, rename and delete. Captions have the tab too, with their own list: a caption's
// style, look and size.
import SwiftUI
import VideoAgentCore

@MainActor @Observable final class TextPresets {
  static let shared = TextPresets()
  struct Preset: Identifiable { let id: String; var name: String; let preset: [String: Any] }
  private(set) var all: [Preset] = []
  private static let key = "textPresets"

  init() { load() }

  /// The saved looks as they are on this device now.
  func refresh() async throws { load() }
  func save(name: String, preset: [String: Any]) async throws {
    try write(all + [Preset(id: UUID().uuidString, name: name, preset: preset)])
  }
  func rename(_ p: Preset, to name: String) async throws {
    try write(all.map { $0.id == p.id ? Preset(id: $0.id, name: name, preset: $0.preset) : $0 })
  }
  func delete(_ p: Preset) async throws { try write(all.filter { $0.id != p.id }) }

  private func load() {
    let list = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
    all = list.compactMap { d in
      guard let id = d["id"] as? String, let p = d["preset"] as? [String: Any] else { return nil }
      return Preset(id: id, name: d["name"] as? String ?? "My look", preset: p)
    }
  }

  private func write(_ list: [Preset]) throws {
    let data = try JSONSerialization.data(withJSONObject: list.map { ["id": $0.id, "name": $0.name, "preset": $0.preset] as [String: Any] })
    UserDefaults.standard.set(data, forKey: Self.key)
    all = list
  }
}

struct TextPresetsGrid: View {
  let model: TimelineEditorModel
  let picked: () -> Void
  @State private var presets = TextPresets.shared
  @State private var naming = false
  @State private var renaming: TextPresets.Preset?
  @State private var name = ""
  @State private var problem: String?
  @MainActor private static var tiles: [String: UIImage] = [:]

  var body: some View {
    VStack(spacing: 6) {
      Button { name = ""; naming = true } label: {
        Label("Save as preset", systemImage: "plus").font(.footnote.weight(.semibold)).foregroundStyle(VA.text)
          .frame(maxWidth: .infinity, minHeight: 38).background(VA.bg, in: RoundedRectangle(cornerRadius: 8))
      }
      .buttonStyle(.plain)
      .padding(.horizontal, 12)
      .accessibilityIdentifier("timeline.textPresetSave")
      ScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
          Button { model.styleText("Preset") { $0.takeTextLookOff($1) } } label: {
            tile { Image(systemName: "circle.slash").font(.system(size: 20)).foregroundStyle(VA.dim) }
          }
          .buttonStyle(.plain)
          .accessibilityLabel("None")
          .accessibilityIdentifier("timeline.textPreset.none")
          ForEach(presets.all.filter { !CaptionPresetsGrid.isCaption($0) }) { p in
            Button { use(p) } label: {
              tile(p.name) { if let img = picture(p) { Image(uiImage: img).resizable().scaledToFit().padding(4) } }
            }
            .buttonStyle(.plain)
            .contextMenu {
              Button("Rename") { name = p.name; renaming = p }
              Button("Delete", role: .destructive) { run { try await presets.delete(p) } }
            }
            .accessibilityLabel(p.name)
            .accessibilityIdentifier("timeline.textPreset.\(p.name)")
          }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
      }
    }
    .padding(.top, 6)
    .task { try? await presets.refresh() }
    .alert("Name this look", isPresented: $naming) {
      TextField("My look", text: $name)
      Button("Save") { save() }
      Button("Cancel", role: .cancel) {}
    }
    .alert("Rename this look", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
      TextField("My look", text: $name)
      Button("Save") { if let p = renaming { let n = name; run { try await presets.rename(p, to: n) } } }
      Button("Cancel", role: .cancel) {}
    }
    .alert("Couldn't do that", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
      Button("OK", role: .cancel) {}
    } message: { Text(problem ?? "") }
  }

  /// A preset on the panel's text. One can name a font this device hasn't got yet: it's fetched first, and
  /// put on the text it was picked for (held as the font picker holds it), so the preview shows what the export will.
  private func use(_ p: TextPresets.Preset) {
    func apply() { model.styleText("Preset") { $0.applyTextPreset($1, p.preset) }; picked() }
    guard let font = p.preset["font"] as? String, !FontDownloads.hasText(font) else { apply(); return }
    let draft = model.textDraft != nil ? model.textDraftTicket : nil, wasDraft = model.textDraft
    let text = model.selectedText.flatMap { model.cut.texts.indices.contains($0) ? model.cut.texts[$0] : nil }
    guard draft != nil || text != nil else { return }
    Task {
      _ = await FontDownloads.fetchText(font)           // if it can't be had, the look goes on anyway
      if let draft, let wasDraft { model.draftPresetArrived(p.preset, ticket: draft, over: wasDraft); return }
      if let text, let j = model.selectedText, model.cut.texts.indices.contains(j), model.cut.texts[j] == text { apply() }
    }
  }

  private func save() {
    guard let preset = model.panelTextPreset else { return }
    let n = name.trimmingCharacters(in: .whitespaces).isEmpty ? "My look" : name
    run { try await presets.save(name: n, preset: preset) }
  }

  private func run(_ work: @escaping () async throws -> Void) {
    Task { do { try await work() } catch { problem = error.localizedDescription } }
  }

  /// A preset's tile: "Aa" drawn in its look.
  private func picture(_ p: TextPresets.Preset) -> UIImage? {
    if let img = Self.tiles[p.id] { return img }
    var b = EditDocument.TextBlock(lines: ["Aa"], size: 48, top: 0, from: 0, to: 1)
    let probe = TimelineCut.previewBlock(b, preset: p.preset)
    b = probe
    guard let made = Graphics.textBlock(b, frameW: 300) else { return nil }
    let img = UIImage(cgImage: made.image)
    Self.tiles[p.id] = img
    return img
  }

  private func tile(_ name: String? = nil, @ViewBuilder _ face: () -> some View) -> some View {
    VStack(spacing: 3) {
      ZStack { RoundedRectangle(cornerRadius: 8).fill(VA.bg); face() }.frame(height: 56)
      if let name { Text(name).font(.system(size: 10)).foregroundStyle(VA.dim).lineLimit(1) }
    }
  }
}

/// Captions' Presets: Save as preset over a grid of saved caption looks, each a tap (with Apply to all, as the other tabs).
struct CaptionPresetsGrid: View {
  let model: TimelineEditorModel
  let keys: [String]
  let all: Bool
  @State private var presets = TextPresets.shared
  @State private var naming = false
  @State private var renaming: TextPresets.Preset?
  @State private var name = ""
  @State private var problem: String?

  static func isCaption(_ p: TextPresets.Preset) -> Bool { p.preset["kind"] as? String == "caption" }

  var body: some View {
    VStack(spacing: 6) {
      Button { name = ""; naming = true } label: {
        Label("Save as preset", systemImage: "plus").font(.footnote.weight(.semibold)).foregroundStyle(VA.text)
          .frame(maxWidth: .infinity, minHeight: 38).background(VA.bg, in: RoundedRectangle(cornerRadius: 8))
      }
      .buttonStyle(.plain)
      .padding(.horizontal, 12)
      .accessibilityIdentifier("timeline.captionPresetSave")
      ScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
          ForEach(presets.all.filter(Self.isCaption)) { p in
            Button { model.applyCaptionPreset(keys, p.preset, all: all) } label: {
              VStack(spacing: 3) {
                ZStack {
                  CaptionStylePanel.tile
                  if let s = CaptionCatalog.shared.styles.first(where: { $0.id == p.preset["style"] as? String }) { CaptionWords(style: s, scale: 0.42).padding(.horizontal, 4) }
                }
                .frame(height: 56).clipShape(RoundedRectangle(cornerRadius: 8))
                Text(p.name).font(.system(size: 10)).foregroundStyle(VA.dim).lineLimit(1)
              }
            }
            .buttonStyle(.plain)
            .contextMenu {
              Button("Rename") { name = p.name; renaming = p }
              Button("Delete", role: .destructive) { run { try await presets.delete(p) } }
            }
            .accessibilityLabel(p.name)
            .accessibilityIdentifier("timeline.captionPreset.\(p.name)")
          }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
      }
    }
    .padding(.top, 2)
    .task { try? await presets.refresh() }
    .alert("Name this look", isPresented: $naming) {
      TextField("My look", text: $name)
      Button("Save") { save() }
      Button("Cancel", role: .cancel) {}
    }
    .alert("Rename this look", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
      TextField("My look", text: $name)
      Button("Save") { if let p = renaming { let n = name; run { try await presets.rename(p, to: n) } } }
      Button("Cancel", role: .cancel) {}
    }
    .alert("Couldn't do that", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
      Button("OK", role: .cancel) {}
    } message: { Text(problem ?? "") }
  }

  private func save() {
    guard let line = model.captionLines.first(where: { keys.contains($0.key) }) else { return }
    let preset = model.captionPreset(line)
    let n = name.trimmingCharacters(in: .whitespaces).isEmpty ? "My look" : name
    run { try await presets.save(name: n, preset: preset) }
  }

  private func run(_ work: @escaping () async throws -> Void) {
    Task { do { try await work() } catch { problem = error.localizedDescription } }
  }
}
