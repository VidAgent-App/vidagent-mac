// The timeline editor's audio: Audio › Extract's picker (a video's sound, or a song in the video's Media, onto
// the lane at the playhead) and an audio track's Fade (in and out, each up to 10 seconds).
import SwiftUI
import AVFoundation
import PhotosUI
import VideoAgentCore

/// The video's Media that has sound to put on the audio lane: its videos and its songs, with how long each is; and From
/// Photos, the sound of any video in Photos (Apple's picker, so no Photos permission and no confirm step: a pick extracts
/// straight away, and only the sound joins this video's Media).
struct AudioExtractPicker: View {
  let store: ProjectStore
  let done: (_ clip: String, _ length: Double) -> Void
  /// A video from Photos's sound, as a file ready to join the Media.
  let fromPhotos: (URL) -> Void
  let cancel: () -> Void
  @State private var lengths: [String: Double] = [:]
  @State private var picked: PhotosPickerItem?
  @State private var taking = false
  @State private var problem: String?
  /// The pick being brought in; Cancel stops it, so a slow video can't arrive after the sheet has gone.
  @State private var work: Task<Void, Never>?

  private var sources: [ImportedClip] { store.clips.filter { $0.kind == .video || $0.kind == .audio } }

  var body: some View {
    NavigationStack {
      List {
        Section {
          // a UI check (-uiPreview -uiTestPickVideo) takes the fixture's noisy movie instead of going to Photos
          if ProcessInfo.processInfo.arguments.contains("-uiPreview"), ProcessInfo.processInfo.arguments.contains("-uiTestPickVideo") {
            Button { work = Task { await take(store.media["Noisy speech"]) } } label: { fromPhotosLabel }
              .disabled(taking)
              .accessibilityIdentifier("timeline.extractFromPhotos")
          } else {
            PhotosPicker(selection: $picked, matching: .videos, preferredItemEncoding: .current) { fromPhotosLabel }
              .disabled(taking)                                   // one pick at a time
              .accessibilityIdentifier("timeline.extractFromPhotos")
          }
          if taking { HStack { ProgressView(); Text("Getting its sound…").foregroundStyle(VA.dim) } }
          if let problem { Text(problem).font(.caption).foregroundStyle(.red).accessibilityIdentifier("timeline.extract.problem") }
        } footer: {
          Text("Any video on this Mac: only its sound joins this video's Media.")
        }
        if sources.isEmpty {
          Text("This video's Media has no videos or songs yet.").foregroundStyle(VA.dim)
        }
        ForEach(sources) { c in
          Button {
            if let length = lengths[c.id] { done(c.id, length) }
          } label: {
            HStack(spacing: 12) {
              Image(systemName: c.kind == .audio ? "music.note" : "film").foregroundStyle(VA.gold).frame(width: 24)
              VStack(alignment: .leading, spacing: 2) {
                Text(c.id).foregroundStyle(VA.text).lineLimit(1)
                Text(c.kind == .audio ? "Song" : "Its sound").font(.caption).foregroundStyle(VA.dim)
              }
              Spacer()
              Text(lengths[c.id].map(TimelineEditor.clock) ?? "…").font(.caption.monospacedDigit()).foregroundStyle(VA.dim)
            }
          }
          .disabled(lengths[c.id] == nil)
          .accessibilityIdentifier("timeline.extract." + c.id)
        }
      }
      .navigationTitle("Extract")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { work?.cancel(); cancel() } } }
      .onChange(of: picked) {
        guard let item = picked else { return }
        taking = true; problem = nil
        work = Task {
          let movie = try? await item.loadTransferable(type: PickedMovie.self)
          picked = nil
          guard !Task.isCancelled else {
            if let movie { try? FileManager.default.removeItem(at: movie.url) }
            taking = false
            return
          }
          if let movie { await take(movie.url, delete: true) } else { taking = false; problem = "That video couldn't be opened. Try another one." }
        }
      }
      .onDisappear { work?.cancel() }
      .task {
        for c in sources where lengths[c.id] == nil {
          // the analysis knows a video's length; a song (or a video not analyzed yet) is read from its file
          if let d = store.analysis(for: c.id)?.duration, d > 0 { lengths[c.id] = d; continue }
          let asset = AVURLAsset(url: c.file)
          guard (try? await asset.loadTracks(withMediaType: .audio).first) != nil, let d = try? await asset.load(.duration).seconds, d > 0 else { continue }
          lengths[c.id] = d
        }
      }
    }
    .preferredColorScheme(.dark)
    .interactiveDismissDisabled(taking)
  }

  private var fromPhotosLabel: some View {
    Label("From Photos", systemImage: "photo.on.rectangle").foregroundStyle(VA.text)
  }

  /// The sound of `movie` as an m4a, then on to the Media; the video itself isn't kept (`delete`: a copy Photos gave us).
  private func take(_ movie: URL?, delete: Bool = false) async {
    guard let movie else { return }
    taking = true; problem = nil
    defer { taking = false; if delete { try? FileManager.default.removeItem(at: movie) } }
    do {
      let sound = try await AudioMaker.sound(of: movie)
      guard !Task.isCancelled else { try? FileManager.default.removeItem(at: sound); return }
      fromPhotos(sound)
    } catch {
      if !Task.isCancelled { problem = error.localizedDescription }
    }
  }
}

/// Enhance voice for an audio clip (its tools, and Record's): a switch and Noise cleanup from 0 to 100, set at
/// 75. Cleaned on the device (VoiceEnhancer).
struct EnhanceVoicePanel: View {
  let model: TimelineEditorModel
  let track: Int?
  let close: () -> Void

  private var strength: Double? {
    if let track { return model.cut.trackEnhance(track) }
    if let o = model.selectedClipOverlay { return model.cut.clipOverlayEnhance(o) }
    return model.selected.flatMap(model.cut.pieceEnhance)
  }
  private var removesVoice: Bool {
    if let track { return model.cut.trackRemovesVoice(track) }
    return model.isolation == .remove
  }

  var body: some View {
    let strength = strength
    VStack(spacing: 0) {
      ZStack {
        Text("Enhance voice").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
        Button(action: close) {
          Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Done")
        .accessibilityIdentifier("timeline.enhanceDone")
        .frame(maxWidth: .infinity, alignment: .trailing)
      }
      .padding(.horizontal, 8)
      Rectangle().fill(VA.line).frame(height: 1)
      VStack(spacing: 14) {
        // Isolate voice › Remove voice, set on this sound (its own Isolate voice) or its video: shown here too (its clip
        // may be gone from the timeline); Enhance voice on takes its place
        if removesVoice {
          Toggle(isOn: Binding(get: { true }, set: { if !$0 { model.setTrackRemoveVoice(false) } })) {
            VStack(alignment: .leading, spacing: 2) {
              Text("Remove voice").font(.subheadline).foregroundStyle(VA.text)
              Text("The voice is taken out of this sound (Isolate voice).").font(.caption).foregroundStyle(VA.dim)
            }
          }
          .tint(VA.gold)
          .accessibilityIdentifier("timeline.trackRemoveVoice")
        }
        Toggle("Enhance voice", isOn: Binding(get: { strength != nil }, set: { model.setEnhanceVoice($0) }))
          .tint(VA.gold).foregroundStyle(VA.text).font(.subheadline)
          .accessibilityIdentifier("timeline.enhanceSwitch")
        HStack(spacing: 12) {
          Text("Noise cleanup").font(.footnote).foregroundStyle(strength == nil ? VA.dim : VA.text).fixedSize()
          Slider(value: Binding(get: { (strength ?? TimelineCut.reduceNoise) * 100 }, set: { model.setNoiseCleanup($0 / 100, editing: true) }), in: 0...100) { editing in
            if !editing { model.setNoiseCleanup((self.strength ?? TimelineCut.reduceNoise), editing: false) }
          }
          .tint(VA.gold)
          .disabled(strength == nil)
          .accessibilityLabel("Noise cleanup")
          .accessibilityValue("\(Int(((strength ?? TimelineCut.reduceNoise) * 100).rounded())) percent")
          .accessibilityIdentifier("timeline.enhanceStrength")
        }
      }
      .padding(.horizontal, 16).padding(.top, 14)
      Spacer(minLength: 0)
    }
    .background(VA.card)
  }
}

/// Audio effects (Record's and every audio clip's): Voice filters and Voice characters, each a grid starting with
/// Original. A tap puts the effect on the clip and plays it through; ✓ keeps it (one undo step); press and hold keeps a
/// tile in Favorites, on this device.
struct AudioEffectsPanel: View {
  let model: TimelineEditorModel
  let track: Int
  let close: () -> Void
  /// An overlay's sound instead of a track's.
  var overlay: Int? = nil
  /// A main clip's sound instead.
  var piece: Int? = nil
  @AppStorage("voiceFilterFavorites") private var stored = ""
  @State private var favoritesOnly = false
  @State private var characters = false
  private var favorites: [String] { stored.split(separator: ",").map(String.init) }
  private var current: String? {
    if let overlay { return model.cut.clipOverlays.indices.contains(overlay) ? model.cut.clipOverlays[overlay].voiceFilter : nil }
    if let piece { return model.cut.pieceVoiceFilter(piece) }
    guard model.cut.tracks.indices.contains(track) else { return nil }
    return model.cut.tracks[track].filter
  }
  private var list: [VoiceFilter] { characters ? VoiceFilters.characters : VoiceFilters.all }
  private var shown: [VoiceFilter] { favoritesOnly ? list.filter { favorites.contains($0.id) } : list }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 18) {
        effectTab("Voice filters", on: !characters, id: "timeline.effectsFilters") { characters = false }
        effectTab("Voice characters", on: characters, id: "timeline.effectsCharacters") { characters = true }
        Spacer()
        Button(action: close) {
          Image(systemName: "checkmark").font(.system(size: 17, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Done")
        .accessibilityIdentifier("timeline.effectsDone")
      }
      .padding(.leading, 16).padding(.trailing, 8)
      Rectangle().fill(VA.line).frame(height: 1)
      HStack(spacing: 18) {
        Button { favoritesOnly = true } label: {
          Image(systemName: favoritesOnly ? "bookmark.fill" : "bookmark").font(.system(size: 17)).foregroundStyle(favoritesOnly ? VA.text : VA.dim).frame(height: 30)
        }
        .accessibilityLabel("Favorites")
        .accessibilityAddTraits(favoritesOnly ? .isSelected : [])
        .accessibilityIdentifier("timeline.effectsFavorites")
        Button { favoritesOnly = false } label: {
          Text("All").font(.subheadline.weight(.medium)).foregroundStyle(favoritesOnly ? VA.dim : VA.text).frame(height: 30)
        }
        .accessibilityAddTraits(favoritesOnly ? [] : .isSelected)
        .accessibilityIdentifier("timeline.effectsAll")
        Spacer()
      }
      .buttonStyle(.plain)
      .padding(.horizontal, 16).padding(.vertical, 6)
      ScrollView {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
          tile(nil, "Original")
          ForEach(shown) { tile($0.id, $0.name) }
        }
        .padding(.horizontal, 12)
        if favoritesOnly && shown.isEmpty {
          Text("Press and hold an effect to keep it here.").font(.footnote).foregroundStyle(VA.dim).padding(.top, 14)
        }
      }
      #if DEBUG
      Color.clear.frame(width: 1, height: 1).accessibilityElement().accessibilityIdentifier("timeline.effectReplayed").accessibilityValue(model.lastReplay ?? "")
      #endif
    }
    .background(VA.card)
  }

  private func setEffect(_ id: String?) { model.setAudioEffect(id) }

  private func effectTab(_ title: String, on: Bool, id: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title).font(.subheadline.weight(on ? .semibold : .regular)).foregroundStyle(on ? VA.text : VA.dim)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(on ? .isSelected : [])
    .accessibilityIdentifier(id)
  }

  private func tile(_ id: String?, _ name: String) -> some View {
    let on = current == id
    return ZStack(alignment: .topTrailing) {
      Text(name).font(.caption).foregroundStyle(VA.text).multilineTextAlignment(.center).minimumScaleFactor(0.8).padding(.horizontal, 3)
        .frame(maxWidth: .infinity, minHeight: 62)
      if on && model.makingFilter {
        ProgressView().controlSize(.mini).tint(VA.text).padding(4)
      } else if let id, favorites.contains(id) {
        Image(systemName: "bookmark.fill").font(.system(size: 9)).foregroundStyle(VA.gold).padding(5)
      }
    }
    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    .overlay { if on { RoundedRectangle(cornerRadius: 8).strokeBorder(.white, lineWidth: 2) } }
    .contentShape(RoundedRectangle(cornerRadius: 8))
    .onTapGesture { setEffect(id) }
    .onLongPressGesture(minimumDuration: 0.4) { if let id { toggleFavorite(id) } }
    .accessibilityElement()
    .accessibilityLabel(name)
    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    .accessibilityAction { setEffect(id) }
    .accessibilityIdentifier("timeline.effect.\(id ?? "original")")
  }

  private func toggleFavorite(_ id: String) {
    var list = favorites
    let added = !list.contains(id)
    if added { list.append(id) } else { list.removeAll { $0 == id } }
    stored = list.joined(separator: ",")
    model.noteEffectFavorite(added)
  }
}
