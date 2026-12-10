// Explore › Skills, one path for every skill: what it does, which video, which of its clips, the tool, then back to
// the video. Applying makes remade copies (SkillRemake) and keeps the originals. Inside a video the same tools open
// straight from a clip's menu (SimpleDesign), skipping the first three steps.
import SwiftUI
import AVFoundation
import VideoAgentCore

enum Skill: String, Identifiable {
  case removeBackground, voiceEnhance
  var id: String { rawValue }
  var title: String { switch self { case .removeBackground: "Remove background"; case .voiceEnhance: "Voice Enhance" } }
  var pitch: String {
    switch self {
    case .removeBackground: "Keep the person and change what's behind them: a blur, a color, a pattern or a photo."
    case .voiceEnhance: "Turn down background noise so the voice in a clip comes through clearly."
    }
  }
  var facts: [(icon: String, text: String)] {
    let copy = ("square.on.square", "Makes a remade copy of each clip. Your original stays in Media.")
    let used = ("arrow.triangle.2.circlepath", "Your video uses the copy wherever it used the original")
    switch self {
    case .removeBackground: return [("person.crop.rectangle", "Works on videos and photos with a person in them"), copy, used]
    case .voiceEnhance: return [("waveform", "Works on clips with someone speaking"), copy, used]
    }
  }
  /// The badge on a clip that has this skill applied.
  var badge: String { switch self { case .removeBackground: "person.crop.rectangle.fill"; case .voiceEnhance: "waveform" } }
  /// Clips the skill can be offered for (photos have no sound; audio has no background).
  func offers(_ clip: ImportedClip) -> Bool { self == .removeBackground ? clip.kind != .audio : clip.kind != .photo }
  /// The video uses a remade copy of the clip by this skill (or the clip has the skill set the older, live way).
  @MainActor func applied(_ clip: String, in store: ProjectStore) -> Bool {
    if store.remadeCopy(clip, by: rawValue) != nil { return true }
    switch self {
    case .removeBackground: return store.clipBackgrounds[clip]?.isActive == true
    case .voiceEnhance: return (store.voiceEnhancement[clip] ?? 0) > 0
    }
  }

  enum Fit: Equatable { case checking, fits, no(String) }
  /// Whether a clip suits the skill: a person in a frame, or a sound track. A guess from one frame, so a clip that
  /// doesn't seem to fit can still be chosen.
  @MainActor func fit(_ clip: ImportedClip, in store: ProjectStore) async -> Fit {
    switch self {
    case .voiceEnhance:
      if clip.kind == .audio { return .fits }
      if let channels = store.analysis(for: clip.id)?.media.audioChannels { return channels > 0 ? .fits : .no("No sound") }
      let tracks = (try? await AVURLAsset(url: clip.file).loadTracks(withMediaType: .audio)) ?? []
      return tracks.isEmpty ? .no("No sound") : .fits
    case .removeBackground:
      let at = min(1.2, max(0, (store.analysis(for: clip.id)?.duration ?? 0) / 2))
      guard let cg = await MediaThumb.image(clip.file, maxSide: 720, at: at)?.cgImage else { return .no("No person") }
      let found = await Task.detached(priority: .utility) { PersonCutout.onGround(cg) != nil }.value
      return found ? .fits : .no("No person")
    }
  }
}

/// Where the flow is: the chosen video and clips. An object, so the pushed steps follow its changes.
@MainActor @Observable
final class SkillFlow {
  enum Step: Hashable { case projects, clips, tool, done }
  let skill: Skill
  let library: ProjectLibrary
  var path: [Step] = []
  var target: String { didSet { if target != oldValue { load() } } }
  private(set) var store: ProjectStore?
  var selected: Set<String> = []
  var fits: [String: Skill.Fit] = [:]           // "project/clip"
  var appliedCount = 0

  init(library: ProjectLibrary, skill: Skill) {
    self.library = library
    self.skill = skill
    target = library.current.name
    load()
  }

  var projects: [ProjectLibrary.Summary] { library.summaries.filter(\.started) }
  /// Originals only: a remade copy is changed by remaking its original.
  var clips: [ImportedClip] { (store?.clips ?? []).filter { skill.offers($0) && store?.remade[$0.id] == nil } }
  func fit(_ clip: ImportedClip) -> Skill.Fit { fits["\(target)/\(clip.id)"] ?? .checking }

  private func load() {
    store = target == library.current.name ? library.current : ProjectStore(name: target)
    selected = []
  }
}

/// Explore › Skills › a skill: intro, choose a video, choose clips, the tool, done.
struct SkillSheet: View {
  @State private var flow: SkillFlow
  @Environment(\.dismiss) private var dismiss

  init(library: ProjectLibrary, skill: Skill) {
    _flow = State(initialValue: SkillFlow(library: library, skill: skill))
  }

  var body: some View {
    // `dismiss` from a pushed step would only go back a step, so the steps get the sheet's own
    NavigationStack(path: $flow.path) {
      SkillIntro(flow: flow, close: { dismiss() })
        .navigationDestination(for: SkillFlow.Step.self) { step in
          switch step {
          case .projects: SkillProjects(flow: flow)
          case .clips: SkillClips(flow: flow)
          case .tool: SkillTool(flow: flow)
          case .done: SkillDone(flow: flow, close: { dismiss() })
          }
        }
    }
    .tint(VA.accent)
    .onAppear { flow.library.refresh() }
  }
}

// MARK: 1 · what it does

private struct SkillIntro: View {
  let flow: SkillFlow
  let close: () -> Void
  private var skill: Skill { flow.skill }
  private var thumbs: [URL] { Array(flow.library.summaries.filter(\.started).compactMap(\.thumb).prefix(6)) }
  @State private var copied = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        Group {
          switch skill {
          case .removeBackground: Color.clear.aspectRatio(4.0 / 3, contentMode: .fit).overlay { RemoveBackgroundTile(thumbs: thumbs) }
          case .voiceEnhance: VoiceEnhanceArt().aspectRatio(4.0 / 3, contentMode: .fit)
          }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18)).frame(maxWidth: 520).frame(maxWidth: .infinity)
        Text(skill.title).font(.title2.bold()).foregroundStyle(VA.text)
        Text(skill.pitch).font(.body).foregroundStyle(VA.dim)
        VStack(alignment: .leading, spacing: 12) {
          ForEach(skill.facts, id: \.text) { fact in
            Label { Text(fact.text).foregroundStyle(VA.text) } icon: { Image(systemName: fact.icon).foregroundStyle(VA.accent).frame(width: 24) }
              .font(.subheadline)
          }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).background(VA.card, in: RoundedRectangle(cornerRadius: 16))
        if flow.projects.isEmpty {
          Text("Make a video and add footage to it first, then come back here to choose the clips.")
            .font(.footnote).foregroundStyle(VA.dim)
        }
      }
      .padding(20)
    }
    .safeAreaInset(edge: .bottom) {
      VStack(spacing: 0) {
        SkillButton(title: flow.projects.isEmpty ? "New video" : "Choose a video", id: "skill-choose-video") {
          if flow.projects.isEmpty {
            let targetScene = FrontProbe.keyUserSceneID()
            let multiWindow = FrontProbe.userSceneIDs().count > 1
            if let created = (multiWindow ? flow.library.createProjectForScene() : flow.library.newProject()) {
              close()
              flow.library.postOpenProject(created, sceneID: targetScene, fromSheet: true)
              if !multiWindow { flow.library.atHome = false }
            }
          }
          else { flow.path.append(.projects) }
        }
        // the same skill without the app
        VStack(spacing: 6) {
          Button {
            UIPasteboard.general.string = skill.aiPrompt
            copied = true
            Task { try? await Task.sleep(for: .seconds(2)); copied = false }
          } label: {
            Label(copied ? "Copied" : "Copy AI skill", systemImage: copied ? "checkmark" : "doc.on.doc")
              .font(.subheadline.weight(.semibold)).foregroundStyle(VA.text)
              .frame(maxWidth: .infinity).padding(.vertical, 12).background(VA.ink.opacity(0.08), in: Capsule())
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("skill-copy-ai")
          Text("Paste it into an AI assistant that can run code, to do this on your computer without the app.")
            .font(.caption).foregroundStyle(VA.dim).multilineTextAlignment(.center).frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 20).padding(.bottom, 10)
      }
      .background(VA.bg)
    }
    .background(VA.bg.ignoresSafeArea())
    .navigationTitle(skill.title).navigationBarTitleDisplayMode(.inline)
    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", action: close).accessibilityIdentifier("skill-close") } }
  }
}

// MARK: 2 · which video

/// Every video, in its folders, the way Home shows them; tapping one moves on to its clips.
private struct SkillProjects: View {
  let flow: SkillFlow
  var body: some View {
    ScrollView {
      ProjectsBrowser(library: flow.library, open: { name in
        flow.target = name
        flow.path.append(.clips)
      }, projectFolders: ProjectFolders.shared, picking: true)
      .padding(20)
    }
    .background(VA.bg.ignoresSafeArea())
    .navigationTitle("Choose a video").navigationBarTitleDisplayMode(.inline)
  }
}

// MARK: 3 · which clips

private struct SkillClips: View {
  @Bindable var flow: SkillFlow
  private var skill: Skill { flow.skill }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        if let store = flow.store {
          Text(store.title == "Untitled video" ? "New video" : store.title).font(.headline).foregroundStyle(VA.text)
        }
        Text(summary).font(.footnote).foregroundStyle(VA.dim).accessibilityIdentifier("skill-clips-summary")
        if flow.clips.isEmpty {
          Text(skill == .removeBackground ? "This video has no videos or photos yet." : "This video has no clips with sound yet.")
            .font(.subheadline).foregroundStyle(VA.dim).padding(.vertical, 20)
        } else {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
            ForEach(flow.clips) { clip in SkillClipTile(flow: flow, clip: clip) }
          }
        }
      }
      .padding(20)
    }
    .safeAreaInset(edge: .bottom) {
      let n = flow.selected.count
      SkillButton(title: n == 0 ? "Choose at least one clip" : "Continue with \(n) \(n == 1 ? "clip" : "clips")",
                  id: "skill-continue", enabled: n > 0) { flow.path.append(.tool) }
    }
    .background(VA.bg.ignoresSafeArea())
    .navigationTitle("Choose clips").navigationBarTitleDisplayMode(.inline)
  }

  private var summary: String {
    let clips = flow.clips, known = clips.map(flow.fit).filter { $0 != .checking }
    let good = known.filter { $0 == .fits }.count
    let noun = skill == .removeBackground ? "a person" : "sound"
    if clips.isEmpty || known.count < clips.count { return "Click the clips to change. Checking which have \(noun)…" }
    return "\(good) of \(clips.count) \(clips.count == 1 ? "clip has" : "clips have") \(noun). Click the clips to change."
  }
}

private struct SkillClipTile: View {
  @Bindable var flow: SkillFlow
  let clip: ImportedClip

  var body: some View {
    let on = flow.selected.contains(clip.id), fit = flow.fit(clip), key = "\(flow.target)/\(clip.id)"
    Button {
      if on { flow.selected.remove(clip.id) } else { flow.selected.insert(clip.id) }
    } label: {
      VStack(alignment: .leading, spacing: 4) {
      Color.clear.aspectRatio(9.0 / 16, contentMode: .fit)
        .overlay { MediaThumb(url: clip.file) }
        .overlay {
          if case .no = fit, !on { Color.black.opacity(0.5) }
        }
        .overlay(alignment: .bottom) {
          switch fit {
          case .checking: ProgressView().controlSize(.small).tint(.white).padding(6)
          case .no(let reason):
            Text(reason).font(.caption2.weight(.semibold)).foregroundStyle(.white)
              .padding(.horizontal, 6).padding(.vertical, 3).background(.black.opacity(0.65), in: Capsule()).padding(6)
          case .fits: EmptyView()
          }
        }
        .overlay(alignment: .bottomLeading) {
          if let store = flow.store, flow.skill.applied(clip.id, in: store) {
            Image(systemName: flow.skill.badge).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
              .padding(5).background(.black.opacity(0.65), in: Circle()).padding(5)
              .accessibilityLabel("Already applied")
          }
        }
        .overlay(alignment: .topTrailing) {
          Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 20, weight: .semibold))
            .foregroundStyle(on ? VA.gold : .white).shadow(radius: 2).padding(6)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? VA.gold : .clear, lineWidth: 3))
      Text(clip.file.deletingPathExtension().lastPathComponent).font(.caption2).foregroundStyle(VA.dim).lineLimit(1)
      }
    }
    .buttonStyle(.plain)
    .accessibilityLabel(clip.file.deletingPathExtension().lastPathComponent)
    .accessibilityValue(on ? "Selected" : "Not selected")
    .accessibilityIdentifier("skill-clip-\(clip.id)")
    .task(id: key) {
      guard flow.fits[key] == nil, let store = flow.store else { return }
      let result = await flow.skill.fit(clip, in: store)
      if !Task.isCancelled { flow.fits[key] = result }
    }
  }
}

// MARK: 4 · the tool

private struct SkillTool: View {
  let flow: SkillFlow
  var body: some View {
    switch flow.skill {
    case .removeBackground:
      RemoveBackgroundSheet(library: flow.library, project: flow.target, clipIDs: flow.selected) { finish($0) }
    case .voiceEnhance:
      VoiceEnhanceSheet(library: flow.library, project: flow.target, clipIDs: flow.selected) { finish($0) }
    }
  }
  private func finish(_ count: Int) {
    flow.appliedCount = count
    flow.path.append(.done)
  }
}

// MARK: 5 · done

private struct SkillDone: View {
  let flow: SkillFlow
  let close: () -> Void

  var body: some View {
    let count = flow.appliedCount
    VStack(spacing: 14) {
      Spacer()
      Image(systemName: "checkmark.circle.fill").font(.system(size: 56)).foregroundStyle(VA.gold)
      Text("Made \(count) remade \(count == 1 ? "clip" : "clips")").font(.title2.bold()).foregroundStyle(VA.text)
        .accessibilityIdentifier("skill-done-title")
      if let store = flow.store { Text("in \(store.title)").font(.headline).foregroundStyle(VA.dim) }
      Text((flow.store?.hasEdit == true
            ? "They're in Media beside the originals, and your video is updating to use them."
            : "They're in Media beside the originals, and your AI uses them when it makes this video.")
           + " To switch back, choose Use the original instead in a copy's menu.")
        .font(.subheadline).foregroundStyle(VA.dim).multilineTextAlignment(.center).frame(maxWidth: 360)
        .padding(.horizontal, 20)
      Spacer()
      SkillButton(title: "Open video", id: "skill-open-video") {
        let name = flow.target
        close(); flow.library.open(name); flow.library.atHome = false
      }
      Button("Done", action: close).font(.headline).foregroundStyle(VA.accent).padding(.bottom, 12)
        .accessibilityIdentifier("skill-done")
    }
    .frame(maxWidth: .infinity)
    .background(VA.bg.ignoresSafeArea())
    .navigationBarBackButtonHidden()
    .navigationTitle(flow.skill.title).navigationBarTitleDisplayMode(.inline)
  }
}

/// The flow's main action, pinned to the bottom.
private struct SkillButton: View {
  let title: String
  let id: String
  var enabled = true
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      Text(title).font(.headline).foregroundStyle(.black)
        .frame(maxWidth: .infinity).padding(.vertical, 15).background(VA.gold, in: RoundedRectangle(cornerRadius: 16))
    }
    .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.5)
    .padding(.horizontal, 20).padding(.vertical, 10).background(VA.bg)
    .accessibilityIdentifier(id)
  }
}
