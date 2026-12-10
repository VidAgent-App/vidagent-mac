// Adding media, everywhere a + appears: Photos & videos, Files (video, photo, audio) and Record audio.
// `AddMediaMenu` is the menu; `.mediaSources` presents whichever source was picked and hands back what came in as
// `NewMedia`.
import SwiftUI
import PhotosUI
import AVFoundation
import AVKit
import UniformTypeIdentifiers
import VideoAgentCore

enum MediaSource: String, Identifiable { case library, files, recorder; var id: String { rawValue } }

enum NewMedia {
  case picked([PhotosPickerItem])        // from Photos (videos and photos)
  case files([URL])                      // from Files (security-scoped)
  case made(URL, prefix: String)         // a camera video or a voice recording, in tmp

  /// A photo's file ending from its bytes, so a JPEG or PNG is never written as .heic.
  static func photoExtension(for data: Data) -> String {
    if data.count >= 2 && data[0] == 0xFF && data[1] == 0xD8 { return "jpg" }
    if data.count >= 4 && data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4E && data[3] == 0x47 { return "png" }
    return "heic"
  }
}

struct AddMediaMenu<Label: View>: View {
  let choose: (MediaSource) -> Void
  @ViewBuilder let label: () -> Label
  var body: some View {
    Menu {
      Button("Photos & videos", systemImage: "photo.on.rectangle") { choose(.library) }
      Button("Files", systemImage: "folder") { choose(.files) }
      Button("Record audio", systemImage: "mic") { choose(.recorder) }
    } label: { label() }
  }
}

extension View {
  func mediaSources(_ source: Binding<MediaSource?>, add: @escaping (NewMedia) -> Void) -> some View {
    modifier(MediaSources(source: source, add: add))
  }
}

private struct MediaSources: ViewModifier {
  @Binding var source: MediaSource?
  let add: (NewMedia) -> Void
  @State private var picked: [PhotosPickerItem] = []

  private func showing(_ s: MediaSource) -> Binding<Bool> {
    Binding(get: { source == s }, set: { if !$0, source == s { source = nil } })
  }

  func body(content: Content) -> some View {
    content
      .photosPicker(isPresented: showing(.library), selection: $picked, maxSelectionCount: nil,
                    matching: .any(of: [.videos, .images]), preferredItemEncoding: .current)
      .onChange(of: picked) { _, p in guard !p.isEmpty else { return }; add(.picked(p)); picked = [] }
      .fileImporter(isPresented: showing(.files), allowedContentTypes: [.movie, .image, .audio], allowsMultipleSelection: true) { r in
        if case .success(let urls) = r, !urls.isEmpty { add(.files(urls)) }
      }
      .sheet(isPresented: showing(.recorder)) {
        AudioRecorderView { url in source = nil; if let url { add(.made(url, prefix: "voice")) } }
          .presentationDetents([.height(320)])
          .macSheet(short: true)
      }
  }
}

// MARK: voice recorder

/// Records a voice-over (AAC, 48 kHz mono) with a level meter and a timer.
struct AudioRecorderView: View {
  var script: [String] = []              // lines to read, shown above the timer
  var note: String? = nil
  /// The shortest take it keeps, in seconds, and what it says under the timer until then.
  var minimum: TimeInterval = 0.5
  var tooShort: String? = nil
  /// The button that keeps the take.
  var keepTitle = "Add"
  /// UI tests: a stand-in take of this file, timed as if recorded, so the microphone is never asked for.
  var stand: URL? = nil
  let done: (URL?) -> Void
  @State private var recorder: AVAudioRecorder?
  @State private var standRunning = false
  @State private var standStarted = false
  @State private var level: Float = 0
  @State private var elapsed: TimeInterval = 0
  @State private var denied = false
  private let tick = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

  var body: some View {
    VStack(spacing: 22) {
      HStack {
        Button("Cancel") { stop(keep: false) }.foregroundStyle(VA.dim).accessibilityIdentifier("recorder.cancel")
        Spacer()
        Text(script.isEmpty ? "Record audio" : "Read these lines").font(.headline).foregroundStyle(VA.text)
        Spacer()
        Button(keepTitle) { stop(keep: true) }.fontWeight(.semibold).foregroundStyle(VA.accent)
          .disabled(!started || elapsed < minimum)
          .accessibilityIdentifier("recorder.keep")
      }
      if !script.isEmpty {
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            if let note { Text(note).font(.footnote).foregroundStyle(VA.dim) }
            ForEach(Array(script.enumerated()), id: \.offset) { _, line in
              Text(line).font(.title2.weight(.semibold)).foregroundStyle(VA.text).frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("Pause between lines.").font(.footnote).foregroundStyle(VA.dim)
          }
        }
        .frame(maxHeight: 260)
      }
      if denied {
        VStack(spacing: 12) {
          Text("VidAgent needs the microphone. Turn it on in Settings › VidAgent.").font(.subheadline).foregroundStyle(VA.dim)
            .multilineTextAlignment(.center)
          if let url = URL(string: UIApplication.openSettingsURLString) {
            Button("Open Settings") { UIApplication.shared.open(url) }
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(.black)
              .padding(.horizontal, 18).padding(.vertical, 9)
              .background(VA.gold, in: Capsule())
              .buttonStyle(.plain)
              .accessibilityIdentifier("recorder.openSettings")
          }
        }
      } else {
        Text(String(format: "%d:%04.1f", Int(elapsed) / 60, elapsed.truncatingRemainder(dividingBy: 60)))
          .font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit()).foregroundStyle(VA.text)
          .accessibilityIdentifier("recorder.time")
        if let tooShort, elapsed < minimum {
          Text(tooShort).font(.footnote).foregroundStyle(VA.dim).accessibilityIdentifier("recorder.tooShort")
        }
        HStack(spacing: 4) {
          ForEach(0..<24, id: \.self) { i in
            Capsule().fill(recording ? VA.gold : VA.ink.opacity(0.3))
              .frame(width: 5, height: 8 + CGFloat(level) * 46 * CGFloat(0.4 + 0.6 * abs(sin(Double(i) * 1.7 + elapsed * 6))))
          }
        }
        .frame(height: 56)
        Button { toggle() } label: {
          ZStack {
            Circle().strokeBorder(.white, lineWidth: 4).frame(width: 72, height: 72)
            if recording { RoundedRectangle(cornerRadius: 6).fill(.red).frame(width: 28, height: 28) }
            else { Circle().fill(.red).frame(width: 58, height: 58) }
          }
        }
        .accessibilityLabel(recording ? "Pause recording" : "Record")
        .accessibilityIdentifier("recorder.record")
      }
    }
    .padding(20)
    .frame(maxHeight: .infinity, alignment: .top)
    .background(VA.bg.ignoresSafeArea())
    .onReceive(tick) { _ in
      if standRunning { elapsed += 0.05; level = 0.5; return }
      guard let r = recorder, r.isRecording else { return }
      r.updateMeters()
      level = max(0, min(1, (r.averagePower(forChannel: 0) + 50) / 50))
      elapsed = r.currentTime
    }
    .onDisappear { recorder?.stop() }
  }

  private var recording: Bool { stand != nil ? standRunning : recorder?.isRecording == true }
  private var started: Bool { stand != nil ? standStarted : recorder != nil }

  private func toggle() {
    if stand != nil { standStarted = true; standRunning.toggle(); return }
    if let r = recorder { if r.isRecording { r.pause() } else { r.record() }; return }
    Task {
      guard await AVAudioApplication.requestRecordPermission() else { denied = true; return }
      try? AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
      try? AVAudioSession.sharedInstance().setActive(true)
      let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).m4a")
      let r = try? AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                                                        AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128_000])
      r?.isMeteringEnabled = true
      r?.record()
      recorder = r
    }
  }

  private func stop(keep: Bool) {
    if let stand {
      standRunning = false
      let copy = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).\(stand.pathExtension)")
      done(keep && (try? FileManager.default.copyItem(at: stand, to: copy)) != nil ? copy : nil)
      return
    }
    let url = recorder?.url
    recorder?.stop()
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    if !keep, let url { try? FileManager.default.removeItem(at: url) }
    done(keep ? url : nil)
  }
}

// MARK: thumbnails

/// Playback of a source clip. HDR is tone-mapped as the render reads it, on every frame, by a compositor of our own
/// (HDRToneMap.playbackComposition), so the player matches the finished video instead of showing the iPhone's HLG on
/// an HDR screen, or its first frame pale. An ordinary clip plays as it is.
enum SDRPlayer {
  static func item(_ url: URL) async -> AVPlayerItem {
    await item(asset: AVURLAsset(url: url))
  }

  static func item(asset: AVAsset) async -> AVPlayerItem {
    let item = AVPlayerItem(asset: asset)
    guard let comp = await HDRToneMap.playbackComposition(asset) else { return item }      // (nil for an SDR clip)
    item.videoComposition = comp
    return item
  }
}

/// A tile's picture for any kind: a video frame, the photo, or a waveform for audio.
struct MediaThumb: View {
  let url: URL
  var at: Double = 0.3
  var body: some View {
    switch MediaKind.of(url) {
    case .audio:
      ZStack {
        LinearGradient(colors: [VA.gold.opacity(0.16), VA.card], startPoint: .top, endPoint: .bottom)
        Image(systemName: "waveform").font(.system(size: 26, weight: .semibold)).foregroundStyle(VA.accent)
      }
    case .photo, .video: VideoThumb(url: url, at: at)
    }
  }

  /// Small upright image for any kind (nil for audio), off the main thread.
  static func image(_ url: URL, maxSide: Int = 360, at: Double = 0.3) async -> UIImage? {
    switch MediaKind.of(url) {
    case .audio: return nil
    case .photo: return await Task.detached { PhotoLoader.load(url, maxSide: maxSide).map { UIImage(cgImage: $0) } }.value
    case .video:
      return (try? await Frames.deliveredStill(AVURLAsset(url: url), at: at, maxSide: maxSide)).map { UIImage(cgImage: $0) }
    }
  }
}

/// Full-screen viewer for one piece of media or a render: video and audio play, photos show.
struct MediaViewer: View {
  let url: URL
  @Environment(\.dismiss) private var dismiss
  @State private var player: AVPlayer?
  @State private var photo: UIImage?
  var body: some View {
    ZStack(alignment: .topTrailing) {
      Color.black.ignoresSafeArea()
      if let photo {
        CenteredMediaPhoto(photo: photo)
      } else if let player {
        VideoPlayer(player: player).ignoresSafeArea()
          .overlay { if MediaKind.of(url) == .audio { Image(systemName: "waveform").font(.system(size: 60)).foregroundStyle(VA.accent).allowsHitTesting(false) } }
      }
      Button { dismiss() } label: {
        Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Color.white).frame(width: 38, height: 38).background(.black.opacity(0.6), in: Circle())
      }
      .accessibilityLabel("Close").accessibilityIdentifier("mediaViewerClose")
      .padding(16)
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("mediaViewer.\(url.deletingPathExtension().lastPathComponent)")
    .task {
      if MediaKind.of(url) == .photo { photo = await MediaThumb.image(url, maxSide: 2400) }
      else {
        let p = AVPlayer(playerItem: await SDRPlayer.item(url))
        player = p; p.play()
      }
    }
    .onDisappear { player?.pause() }
  }
}

/// A photo centered in the media cover. The cover's stack aligns to the top-trailing corner for the
/// close button; this takes the whole cover and places the fitted photo on its center.
private struct CenteredMediaPhoto: View {
  let photo: UIImage

  var body: some View {
    GeometryReader { geo in
      let size = Self.fitted(photo.size, in: geo.size)
      Image(uiImage: photo)
        .resizable()
        .frame(width: size.width, height: size.height)
        .position(x: geo.size.width / 2, y: geo.size.height / 2)
    }
    .ignoresSafeArea()
  }

  /// Largest size with the photo's aspect ratio that fits in the cover.
  private static func fitted(_ image: CGSize, in box: CGSize) -> CGSize {
    guard image.width > 0, image.height > 0, box.width > 0, box.height > 0 else { return .zero }
    let scale = min(box.width / image.width, box.height / image.height)
    return CGSize(width: image.width * scale, height: image.height * scale)
  }
}
