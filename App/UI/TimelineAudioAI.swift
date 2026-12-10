// Text to audio in the timeline editor: a full-screen page with the script and the voice, made on this Mac by the on-device
// voice (App/FreeVoice.swift), saved into the video's Media and put on the lane at the playhead.
import SwiftUI
import AVFoundation
import VideoAgentCore

/// The voice Text to audio speaks in, and the sound of a clip as a file.
enum AudioMaker {
  struct Failure: LocalizedError { var errorDescription: String? }
  struct Voice: Identifiable, Hashable {
    let id: String; let name: String; var preview: String? = nil
  }
  /// Ivy's tile in Text to audio's strip, on a Mac that can make her.
  static var freeVoice: Voice { Voice(id: FreeVoice.voiceID, name: FreeVoice.name, preview: FreeVoice.sample?.absoluteString) }

  /// UI tests (-uiPreview with -uiTestVoices): the voice's test mode (FreeVoice.testing) reads this.
  static var testing: Bool { ProcessInfo.processInfo.arguments.contains("-uiPreview") && ProcessInfo.processInfo.arguments.contains("-uiTestVoices") }

  /// Speech in the on-device voice (`fields`: "voice" and "text"): the file, with the words it says and when.
  static func speak(_ fields: [String: Any], project: String) async throws -> (file: URL, words: [Word]?) {
    guard FreeVoice.isFree(fields["voice"] as? String) else { throw Failure(errorDescription: "That voice isn't on this Mac") }
    let spoken = try await FreeVoice.shared.speak(fields["text"] as? String ?? "") { _ in }
    return (spoken.file, spoken.words)
  }

  /// A video's sound as an m4a. Throws if it has none.
  static func sound(of clip: URL) async throws -> URL {
    let asset = AVURLAsset(url: clip)
    guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else { throw Failure(errorDescription: "That video has no sound") }
    guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw Failure(errorDescription: "Couldn't read its sound") }
    let out = FileManager.default.temporaryDirectory.appendingPathComponent("sound-\(UUID().uuidString).m4a")
    try await session.export(to: out, as: .m4a)
    return out
  }
}

/// Audio › Text to audio, a full-screen page: × and Next, the script (its card opens the editor), and the voice as a
/// named tile, framed when chosen. Next makes the speech, with a card saying how far along it is and a × that stops it.
/// The voice is Ivy, made on this Mac (App/FreeVoice.swift); the first time she's used, Next asks before downloading
/// her, and the card shows the download and then how many of the script's pieces are made. With Voiceover off, Next
/// makes captions alone.
struct SpeechMaker: View {
  let store: ProjectStore
  /// The speech made (nil with Voiceover off), its script, and when its words are said.
  let made: (URL?, String, [Word]?) -> Void
  let cancel: () -> Void
  var captions = false
  @State private var text = ""
  @State private var askSplit = false
  @State private var voiceover = true
  @State private var voice: String?
  @State private var problem: String?
  @State private var editing = false
  @State private var player = FXPlayer()
  @State private var work: Task<Void, Never>?
  /// How far along the speech is, while it's made.
  @State private var progress: Double?
  /// Next asks before Ivy's first download.
  @State private var askDownload = false
  private var freeVoice: FreeVoice { FreeVoice.shared }

  private var words: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
  /// Ivy, on a Mac that can make her.
  private var voices: [AudioMaker.Voice] { FreeVoice.available ? [AudioMaker.freeVoice] : [] }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        Button(action: cancel) {
          Image(systemName: "xmark").font(.system(size: 18, weight: .medium)).foregroundStyle(VA.text).frame(width: 44, height: 44)
        }
        .accessibilityLabel("Close")
        .accessibilityIdentifier("timeline.speechClose")
        Spacer()
        Button { if captions, TimelineCut.asksToSplit(words) { askSplit = true } else { next() } } label: {
          Text("Next").font(.subheadline.weight(.semibold)).foregroundStyle(.black).padding(.horizontal, 16).padding(.vertical, 9)
            .background(VA.gold.opacity(canMake ? 1 : 0.4), in: RoundedRectangle(cornerRadius: 9))
        }
        .disabled(!canMake)
        .accessibilityIdentifier("timeline.speechMake")
      }
      .padding(.horizontal, 8)
      Button { editing = true } label: { scriptCard }
        .buttonStyle(.plain)
        .accessibilityIdentifier("timeline.speechScript")
        .padding(.horizontal, 12).padding(.top, 6)
      Button { voiceover.toggle() } label: {
        HStack(spacing: 8) {
          Image(systemName: voiceover ? "checkmark.circle.fill" : "circle").font(.system(size: 20)).foregroundStyle(voiceover ? VA.gold : VA.dim)
          Text("Voiceover").font(.subheadline).foregroundStyle(VA.text)
        }
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(voiceover ? .isSelected : [])
      .accessibilityIdentifier("timeline.speechVoiceover")
      .padding(.horizontal, 14).padding(.top, 18).padding(.bottom, 8)
      strip.opacity(voiceover ? 1 : 0.35).allowsHitTesting(voiceover)
      if voices.isEmpty {
        Text("The voice needs a Mac with Apple silicon and 8 GB of memory or more. Turn off Voiceover to make captions alone.")
          .font(.footnote).foregroundStyle(VA.dim).padding(.horizontal, 14).padding(.top, 12)
          .accessibilityIdentifier("timeline.speechNoVoice")
      }
      if let problem {
        Text(problem).font(.footnote).foregroundStyle(.red).padding(.horizontal, 14).padding(.top, 12)
          .accessibilityIdentifier("timeline.speechProblem")
      }
      Spacer(minLength: 16)
    }
    .background(VA.bg.ignoresSafeArea())
    .preferredColorScheme(.dark)
    .overlay { if let progress { generating(progress) } }
    .onAppear { if voice == nil { voice = voices.first?.id } }
    .fullScreenCover(isPresented: $editing) { ScriptEditor(script: $text) { editing = false } }
    .alert("Split text automatically?", isPresented: $askSplit) {
      Button("Split") { text = TimelineCut.splitScript(text); next() }
        .accessibilityIdentifier("timeline.captionsSplit")
      Button("Don't split") { next() }
        .accessibilityIdentifier("timeline.captionsDontSplit")
      Button("Cancel", role: .cancel) {}
    } message: {
      Text("Your text will be automatically split into separate captions.")
    }
    .alert("Download the voice?", isPresented: $askDownload) {
      Button("Download") { makeFree() }
        .accessibilityIdentifier("timeline.freeVoiceDownload")
      Button("Not now", role: .cancel) {}
    } message: {
      Text(FreeVoice.downloadQuestion(cellular: freeVoice.onCellular))
    }
    .onDisappear { work?.cancel(); player.stop(); freeVoice.unload() }
  }

  private var canMake: Bool { (voice != nil || !voiceover) && !words.isEmpty && text.count <= 3000 && progress == nil }

  private var scriptCard: some View {
    VStack(alignment: .leading, spacing: 6) {
      if text.isEmpty {
        Image(systemName: "quote.opening").font(.system(size: 22, weight: .bold)).foregroundStyle(VA.dim)
        Text("Enter text").foregroundStyle(VA.dim)
        Text("Paste your text here, and insert line breaks to split it into separate captions.").foregroundStyle(VA.dim)
      } else {
        Text(text).foregroundStyle(VA.text).lineLimit(14)
      }
    }
    .font(.body)
    .multilineTextAlignment(.leading)
    .frame(maxWidth: .infinity, minHeight: 300, alignment: .topLeading)
    .padding(16)
    .background(VA.card, in: RoundedRectangle(cornerRadius: 14))
  }

  private var strip: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(alignment: .top, spacing: 10) {
        ForEach(voices) { tile($0) }
      }
      .padding(.horizontal, 12)
    }
    .accessibilityIdentifier("timeline.voiceStrip")
  }

  private func tile(_ v: AudioMaker.Voice) -> some View {
    let on = voice == v.id
    return VStack(spacing: 5) {
      ZStack {
        RoundedRectangle(cornerRadius: 10).fill(Self.art(v.id))
        Text(String(v.name.prefix(1)).uppercased()).font(.title2.weight(.semibold)).foregroundStyle(.white.opacity(on ? 0.25 : 0.9))
      }
      .frame(width: 72, height: 72)
      .overlay { if on { RoundedRectangle(cornerRadius: 10).strokeBorder(.white, lineWidth: 2) } }
      Text(v.name).font(.caption).foregroundStyle(on ? VA.text : VA.dim).lineLimit(1).frame(width: 76)
    }
    .contentShape(Rectangle())
    .onTapGesture { tapped(v) }
    .contextMenu {
      if freeVoice.downloaded {
        Button("Remove download (\(FreeVoice.size))", role: .destructive) { freeVoice.remove() }
      }
    }
    .accessibilityElement()
    .accessibilityLabel(v.name)
    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    .accessibilityAction { tapped(v) }
    .accessibilityIdentifier("timeline.voice." + v.id)
  }

  /// A tap chooses the voice and plays its sample.
  private func tapped(_ v: AudioMaker.Voice) {
    voice = v.id
    player.toggle(v.id, url: v.preview.flatMap(URL.init(string:)))
  }

  /// A voice's tile, its colours from its id.
  static func art(_ id: String) -> LinearGradient {
    let n = id.unicodeScalars.reduce(UInt32(7)) { ($0 &* 31) &+ $1.value }
    let hue = Double(n % 360) / 360
    return LinearGradient(colors: [Color(hue: hue, saturation: 0.55, brightness: 0.72), Color(hue: (hue + 0.09).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.42)],
                          startPoint: .topLeading, endPoint: .bottomTrailing)
  }

  private func generating(_ p: Double) -> some View {
    ZStack {
      Color.black.opacity(0.55).ignoresSafeArea()
      HStack(spacing: 12) {
        Group {
          if let d = freeVoice.downloading { Text("Downloading the voice… \(Int((d * 100).rounded()))%") }
          else { Text("Generating captions and speech… \(Int((p * 100).rounded()))%") }
        }
        .font(.subheadline.monospacedDigit()).foregroundStyle(VA.text)
        .accessibilityIdentifier("timeline.speechProgress")
        Button(action: stop) { Image(systemName: "xmark").foregroundStyle(VA.text).frame(width: 30, height: 30) }
          .accessibilityLabel("Stop")
          .accessibilityIdentifier("timeline.speechCancel")
      }
      .padding(.leading, 18).padding(.trailing, 8).padding(.vertical, 8)
      .background(VA.card, in: RoundedRectangle(cornerRadius: 12))
    }
  }

  private func stop() { work?.cancel(); work = nil; progress = nil }

  private func next() {
    guard canMake else { return }
    guard voiceover, voice != nil else { made(nil, words, nil); return }   // captions alone, at a reading pace
    if freeVoice.downloaded { makeFree() } else { player.stop(); askDownload = true }
  }

  /// Ivy: downloaded first if she isn't here yet (the card says how far), then made on this Mac, piece by piece.
  private func makeFree() {
    guard canMake else { return }
    problem = nil
    progress = 0
    let script = words
    work = Task {
      do {
        try await freeVoice.download()
        progress = 0
        let spoken = try await freeVoice.speak(script) { done in
          Task { @MainActor in if progress != nil { progress = min(0.99, done) } }
        }
        try Task.checkCancellation()
        progress = nil
        made(spoken.file, script, spoken.words)
      } catch {
        guard !Task.isCancelled, !(error is CancellationError) else { return }
        progress = nil
        problem = error.localizedDescription
      }
    }
  }
}
