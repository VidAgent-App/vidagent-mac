// Voice Enhance: cleans the voice in chosen clips. Its sheet plays the original against the enhanced voice at a chosen
// strength, and Apply makes a remade copy of each clip in Media, beside the original, which the video then uses.
import SwiftUI
import AVFoundation
import VideoAgentCore

struct VoiceEnhanceTile: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      VoiceEnhanceArt().aspectRatio(4.0 / 5, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 14))
      Text("Voice Enhance").font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
      Text("Less noise. A clearer voice.").font(.caption).foregroundStyle(VA.dim)
    }.contentShape(Rectangle())
  }
}

/// The skill's picture: a noisy waveform turning clean.
struct VoiceEnhanceArt: View {
  var body: some View {
    ZStack {
      LinearGradient(colors: [Color(red: 0.12, green: 0.2, blue: 0.23), Color(red: 0.05, green: 0.09, blue: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
      VStack(spacing: 20) {
        Image(systemName: "waveform.badge.mic").font(.system(size: 42, weight: .light)).foregroundStyle(VA.gold)
        HStack(alignment: .center, spacing: 4) {
          ForEach(0..<23) { i in
            Capsule().fill(i < 11 ? Color.white.opacity(0.25) : VA.gold)
              .frame(width: 3, height: CGFloat(8 + ((i * 17 + 7) % 34)))
          }
        }.accessibilityHidden(true)
      }
    }
  }
}

@MainActor @Observable
final class VoiceEnhancePreview {
  var preparing = false
  var mixing = false
  var progress = 0.0
  var problem: String?
  var duration = 0.0
  var playing = false
  var enhancedSelected = true
  var ready = false
  var waveform: [Float] = []
  private var original: [Float] = []
  private var enhanced: [Float] = []
  private var beforePlayer: AVAudioPlayer?
  private var afterPlayer: AVAudioPlayer?
  private var folder: URL?
  private var generation = UUID()
  private var mixTask: Task<Void, Never>?
  private var endTask: Task<Void, Never>?
  private var player: AVAudioPlayer? { enhancedSelected ? afterPlayer : beforePlayer }

  func clear() {
    generation = UUID(); mixTask?.cancel(); mixTask = nil
    stop(); beforePlayer = nil; afterPlayer = nil
    original = []; enhanced = []; waveform = []; ready = false; preparing = false; mixing = false
    if let folder { try? FileManager.default.removeItem(at: folder) }; folder = nil
  }

  func prepare(url: URL, start: Double, strength: Double) async {
    clear(); problem = nil; preparing = true; progress = 0
    let token = generation
    let worker = Task.detached(priority: .userInitiated) { () throws -> ([Float], [Float], Double) in
      let asset = AVURLAsset(url: url)
      let duration = try await asset.load(.duration).seconds
      guard duration.isFinite, duration > 0 else { throw VoiceEnhanceError.invalidAudio }
      let from = min(max(0, start), max(0, duration - 0.1)), warmup = max(0, from - 2)
      let range = CMTimeRange(start: CMTime(seconds: warmup, preferredTimescale: 48_000),
                             duration: CMTime(seconds: min(12, duration - from) + from - warmup, preferredTimescale: 48_000))
      let audio = try await AudioDecoder.decodeMono(asset, sampleRate: 48_000, timeRange: range)
      guard !audio.samples.isEmpty else { throw VoiceEnhanceError.invalidAudio }
      let enhanced = try await VoiceEnhancer.shared.enhance(audio.samples) { [weak self] value in
        Task { @MainActor [weak self] in if self?.generation == token { self?.progress = value } }
      }
      try Task.checkCancellation()
      let skip = min(audio.samples.count, Int(((from - warmup) * 48_000).rounded()))
      return (Array(audio.samples.dropFirst(skip)), Array(enhanced.dropFirst(skip)), duration)
    }
    do {
      let result = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
      guard !Task.isCancelled, generation == token else { return }
      original = result.0; enhanced = result.1; duration = result.2
      waveform = stride(from: 0, to: original.count, by: max(1, original.count / 60)).map { at in
        let end = min(original.count, at + max(1, original.count / 60))
        return original[at..<end].map { abs($0) }.max() ?? 0
      }
      preparing = false
      remix(strength: strength)
    } catch {
      guard !Task.isCancelled, generation == token else { return }
      preparing = false; problem = "Couldn't prepare this voice: \(error.localizedDescription)"
    }
  }

  func remix(strength: Double) {
    guard !original.isEmpty else { return }
    mixTask?.cancel()
    let cursor = player?.currentTime ?? 0
    stop(); mixing = true; ready = false
    let source = original, clean = enhanced, token = generation
    mixTask = Task {
      do {
        try await Task.sleep(for: .milliseconds(180))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("voice-preview-\(UUID().uuidString)")
        var retained = false
        defer { if !retained { try? FileManager.default.removeItem(at: directory) } }
        let worker = Task.detached(priority: .userInitiated) {
          let pair = try VoiceEnhanceMix.preview(original: source, enhanced: clean, strength: strength)
          try Task.checkCancellation()
          try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
          do {
            try AudioDecoder.writeWAV(.init(sampleRate: 48_000, samples: pair.before), to: directory.appendingPathComponent("before.wav"))
            try AudioDecoder.writeWAV(.init(sampleRate: 48_000, samples: pair.after), to: directory.appendingPathComponent("after.wav"))
          } catch { try? FileManager.default.removeItem(at: directory); throw error }
        }
        defer { worker.cancel() }
        try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
        guard !Task.isCancelled, generation == token else { try? FileManager.default.removeItem(at: directory); return }
        let before = try AVAudioPlayer(contentsOf: directory.appendingPathComponent("before.wav"))
        let after = try AVAudioPlayer(contentsOf: directory.appendingPathComponent("after.wav"))
        before.prepareToPlay(); after.prepareToPlay()
        before.currentTime = min(cursor, max(0, before.duration - 0.01)); after.currentTime = before.currentTime
        beforePlayer = before; afterPlayer = after
        if let folder { try? FileManager.default.removeItem(at: folder) }; folder = directory
        retained = true
        mixing = false; ready = true
      } catch is CancellationError {} catch {
        if generation == token { mixing = false; problem = "Couldn't play the preview: \(error.localizedDescription)" }
      }
    }
  }

  func selectEnhanced(_ selected: Bool) {
    let cursor = player?.currentTime ?? 0, resume = playing
    stop(); enhancedSelected = selected; player?.currentTime = cursor
    if resume { togglePlayback() }
  }

  func togglePlayback() {
    guard ready, let player else { return }
    if playing { stop(); return }
    do {
      if player.currentTime >= player.duration - 0.05 { player.currentTime = 0 }
      playing = player.play()
      endTask?.cancel()
      endTask = Task {
        while !Task.isCancelled, playing {
          try? await Task.sleep(for: .milliseconds(100))
          if !Task.isCancelled, self.player?.isPlaying != true { playing = false; self.player?.currentTime = 0 }
        }
      }
    } catch { problem = error.localizedDescription }
  }

  func stop() { beforePlayer?.pause(); afterPlayer?.pause(); playing = false; endTask?.cancel(); endTask = nil }
}

/// Opened from Explore's skill flow (`onApplied` set: the flow shows what's next) and from a clip's menu or badge in
/// Media. The clips are always chosen before it opens; with several, tap one to preview it.
struct VoiceEnhanceSheet: View {
  @Bindable var library: ProjectLibrary
  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scenePhase
  private let target: String
  private let clipIDs: Set<String>
  private let onApplied: ((Int) -> Void)?
  @State private var store: ProjectStore?
  @State private var clipID = ""
  @State private var strength = 0.75
  @State private var start = 0.0
  @State private var committedStart = 0.0
  @State private var notice: String?
  @State private var preview = VoiceEnhancePreview()
  @State private var making = false
  @State private var progress = 0.0
  private static let skill = Skill.voiceEnhance.rawValue
  private var clips: [ImportedClip] { (store?.clips ?? []).filter { clipIDs.contains($0.id) && $0.kind != .photo && store?.remade[$0.id] == nil } }
  private var clip: ImportedClip? { clips.first { $0.id == clipID } }
  /// The strength the clip's voice copy was made with (or set the older way), else nil.
  private func saved(_ id: String) -> Double? {
    if let strength = store?.remadeCopy(id, by: Self.skill)?.made.strength { return strength }
    return store?.voiceEnhancement[id].flatMap { $0 > 0 ? $0 : nil }
  }
  private var anySaved: Bool { clips.contains { saved($0.id) != nil } }
  /// The version to enhance: what the video uses now, minus an earlier voice copy.
  private func base(_ id: String) -> String { store?.remakeBase(id, skill: Self.skill) ?? id }
  private func baseFile(_ clip: ImportedClip) -> URL { store?.sourceMedia[base(clip.id)] ?? clip.file }
  private var key: String { "\(target)|\(clipID)|\(committedStart)" }
  private var count: String { "\(clips.count) \(clips.count == 1 ? "clip" : "clips")" }

  init(library: ProjectLibrary, project: String, clipIDs: Set<String>, onApplied: ((Int) -> Void)? = nil) {
    self.library = library
    target = project
    self.clipIDs = clipIDs
    self.onApplied = onApplied
  }

  var body: some View {
    Group {
      if onApplied != nil { content }
      else {
        NavigationStack {
          content.toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.tint(VA.gold).accessibilityIdentifier("voice-done") } }
        }
      }
    }
    .task(id: target) { loadProject() }
    .task(id: key) {
      guard let clip else { return }
      await preview.prepare(url: baseFile(clip), start: committedStart, strength: strength)
      // The slider may have changed while inference was running.
      if !Task.isCancelled { preview.remix(strength: strength) }
    }
    .onChange(of: clipID) { _, _ in start = 0; committedStart = 0; strength = saved(clipID) ?? 0.75; notice = nil }
    .onChange(of: strength) { _, value in
      if value != saved(clipID) { notice = nil }
      preview.remix(strength: value)
    }
    .onChange(of: scenePhase) { _, phase in if phase != .active { preview.stop() } }
    .onDisappear { preview.clear() }
  }

  private var content: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        Text("Bring your voice forward.").font(.title2.bold()).foregroundStyle(VA.text)
        Text("Listen to the original and the enhanced voice, then choose how much cleanup to use.")
          .font(.subheadline).foregroundStyle(VA.dim)
        if clips.count > 1 { chosenClips }
        if clip == nil {
          ContentUnavailableView("No clip with sound", systemImage: "waveform.badge.plus",
            description: Text("Choose a video clip or voice recording to enhance."))
        } else {
          comparison
          VStack(alignment: .leading, spacing: 8) {
            HStack {
              Text("Strength").font(.headline)
              Spacer()
              Text("\(Int((strength * 100).rounded()))%").monospacedDigit().foregroundStyle(VA.gold)
                .accessibilityIdentifier("voice-strength-value")
            }
            Slider(value: $strength, in: 0...1, step: 0.05).tint(VA.gold)
              .accessibilityLabel("Enhancement strength").accessibilityValue("\(Int((strength * 100).rounded())) percent")
              .accessibilityIdentifier("voice-strength")
            HStack { Text("Original"); Spacer(); Text("Full cleanup") }.font(.caption).foregroundStyle(VA.dim)
          }
          if preview.duration > 12 {
            VStack(alignment: .leading, spacing: 6) {
              Text("Preview from \(Int(start))s").font(.subheadline)
              Slider(value: $start, in: 0...max(0.1, preview.duration - 12), step: 1) { editing in
                if !editing { committedStart = start }
              }.tint(VA.gold).accessibilityLabel("Preview start")
            }
          }
          Text("Compare up to 12 seconds at matched volume. Apply makes a remade copy of each clip in Media, beside the original, and your video uses the copy.")
            .font(.caption).foregroundStyle(VA.dim)
          if anySaved {
            Button("Restore original voice") { restore() }.foregroundStyle(VA.gold).accessibilityIdentifier("voice-restore")
          }
        }
        if let notice { Text(notice).font(.subheadline).foregroundStyle(VA.gold).accessibilityIdentifier("voice-notice") }
        if let error = preview.problem {
          Text(error).font(.subheadline).foregroundStyle(.orange).accessibilityIdentifier("voice-error")
          Button("Try again") { committedStart += 0.001 }.tint(VA.gold)
        }
      }.padding(20)
    }
    .safeAreaInset(edge: .bottom) { if clip != nil { applyButton } }
    .background(VA.bg).foregroundStyle(VA.text).navigationTitle("Voice Enhance").navigationBarTitleDisplayMode(.inline)
  }

  private var chosenClips: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Previewing \(clips.count) clips").font(.caption.weight(.semibold)).foregroundStyle(VA.dim)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(clips) { item in
            Button { clipID = item.id } label: {
              Color.clear.frame(width: 56, height: 72).overlay { MediaThumb(url: item.file) }
                .clipped().clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(clipID == item.id ? VA.gold : .clear, lineWidth: 3))
            }.buttonStyle(.plain).accessibilityLabel("Preview \(item.file.deletingPathExtension().lastPathComponent)")
              .accessibilityIdentifier("voice-preview-\(item.id)")
          }
        }.padding(.vertical, 3)
      }
      Text("One strength for every clip here. Click a clip to hear it.").font(.caption).foregroundStyle(VA.dim)
    }
  }

  private var applyButton: some View {
    Button { if strength == 0 { restore() } else { Task { await apply() } } } label: {
      HStack {
        if making { ProgressView().tint(.black) }
        Text(making ? "Making copies… \(Int((progress * 100).rounded()))%" : strength == 0 ? "Use original voice" : "Apply to \(count)")
      }.fontWeight(.semibold)
        .frame(maxWidth: .infinity).padding(.vertical, 15).background(VA.gold, in: RoundedRectangle(cornerRadius: 14)).foregroundStyle(.black)
    }.buttonStyle(.plain).disabled(!preview.ready || making).opacity(preview.ready ? 1 : 0.45)
      .padding(.horizontal, 20).padding(.vertical, 10).background(VA.bg)
      .accessibilityIdentifier("voice-apply")
  }

  /// A remade copy of each clip with the voice cleaned, used in the video in the clip's place.
  private func apply() async {
    guard let store else { return }
    let todo = clips, level = strength
    preview.stop(); making = true; progress = 0; notice = nil; preview.problem = nil
    defer { making = false }
    var made = 0
    for (i, clip) in todo.enumerated() {
      let from = base(clip.id), file = baseFile(clip)
      do {
        let url = try await SkillRemake.voice(file, kind: MediaKind.of(file), name: SkillRemake.name(file, suffix: "voice"), strength: level) { value in
          Task { @MainActor in progress = (Double(i) + value) / Double(todo.count) }
        }
        // the copy carries the cleanup: an older live setting on the original would clean it twice
        if (store.voiceEnhancement[clip.id] ?? 0) > 0 { try store.setVoiceEnhancement(0, clip: clip.id) }
        _ = try store.addRemade(url, from: clip.id, base: from, skill: Self.skill, strength: level, drawn: false)
        made += 1
      } catch {
        preview.problem = "Couldn't remake \(clip.file.lastPathComponent): \(error.localizedDescription)"
        break
      }
    }
    library.refresh()
    guard made > 0 else { return }
    if let onApplied { onApplied(made); return }
    notice = "Made \(made) remade \(made == 1 ? "clip" : "clips") with the enhanced voice. Your video uses \(made == 1 ? "it" : "them") now; the originals stay in Media."
  }

  /// The video goes back to the original voice; the copies stay in Media.
  private func restore() {
    do {
      for clip in clips {
        try store?.restore(clip.id, skill: Self.skill)
        if (store?.voiceEnhancement[clip.id] ?? 0) > 0 { try store?.setVoiceEnhancement(0, clip: clip.id) }
      }
      notice = "Original voice restored."; library.refresh()
    } catch { preview.problem = error.localizedDescription }
  }

  private var comparison: some View {
    VStack(spacing: 18) {
      HStack(alignment: .center, spacing: 3) {
        ForEach(Array(preview.waveform.enumerated()), id: \.offset) { _, value in
          Capsule().fill(preview.enhancedSelected ? VA.gold : Color.gray)
            .frame(maxWidth: .infinity).frame(height: max(3, min(74, CGFloat(value) * 180)))
        }
      }.frame(height: 80).accessibilityHidden(true)
      Picker("Listen to", selection: Binding(get: { preview.enhancedSelected }, set: { preview.selectEnhanced($0) })) {
        Text("Original").tag(false)
        Text("Enhanced").tag(true)
      }.pickerStyle(.segmented).accessibilityIdentifier("voice-comparison")
      if preview.preparing {
        ProgressView("Preparing preview…", value: preview.progress).tint(VA.gold).accessibilityIdentifier("voice-preparing")
      } else if preview.mixing {
        ProgressView("Updating strength…").font(.caption)
      } else {
        Button { preview.togglePlayback() } label: {
          Label(preview.playing ? "Pause preview" : "Play preview", systemImage: preview.playing ? "pause.fill" : "play.fill")
            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
        }.tint(VA.gold).disabled(!preview.ready).accessibilityIdentifier("voice-play")
      }
    }.padding(18).background(VA.card, in: RoundedRectangle(cornerRadius: 20))
  }

  private func loadProject() {
    preview.clear(); notice = nil
    store = target == library.current.name ? library.current : ProjectStore(name: target)
    clipID = clips.first?.id ?? ""
    strength = saved(clipID) ?? 0.75
    start = 0; committedStart = 0
  }
}
