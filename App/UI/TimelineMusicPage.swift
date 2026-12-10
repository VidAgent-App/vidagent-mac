// Audio › Music: a full-screen page with ✕ and the page's name over Your audio: this video's extracted sounds and songs
// from Files. A row opens when it's tapped: ▶/❚❚, the time and a waveform with a playhead
// (dragging scrubs, pause keeps the place), one open at a time; + puts it in the video.
import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import VideoAgentCore

/// One song at a time to hear on the page: the open row's, from its start or wherever it was paused.
@MainActor @Observable
final class SongPreview {
  /// The open row's id; at most one is open.
  private(set) var openRow: String?
  private(set) var playing = false
  private(set) var elapsed = 0.0
  @ObservationIgnored private var player: AVPlayer?
  @ObservationIgnored private var observer: Any?
  @ObservationIgnored private var ended: NSObjectProtocol?

  /// A row opened: the song loaded and playing.
  func open(_ id: String, url: URL?) {
    guard openRow != id else { return }
    stop()
    openRow = id
    guard let url else { return }
    let p = AVPlayer(url: url)
    player = p
    observer = p.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] t in
      MainActor.assumeIsolated { if t.seconds.isFinite { self?.elapsed = t.seconds } }
    }
    ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.finished() }
    }
    play()
  }

  func togglePlay() { if playing { pause() } else { play() } }

  /// Goes to a place in the song; it plays on from there if it was playing.
  func seek(to seconds: Double) {
    elapsed = max(0, seconds)
    player?.seek(to: CMTime(seconds: elapsed, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
  }

  func stop() {
    pause()
    if let observer { player?.removeTimeObserver(observer) }
    observer = nil
    if let ended { NotificationCenter.default.removeObserver(ended) }
    ended = nil
    player = nil
    openRow = nil
    elapsed = 0
  }

  private func play() { player?.play(); playing = true }
  private func pause() { player?.pause(); playing = false }

  /// It played to the end: back to the start, paused.
  private func finished() {
    playing = false
    seek(to: 0)
  }
}

/// A song's sound along its open row, with the playhead; dragging scrubs (the page does it).
struct SongWaveform: View {
  let levels: [Double]
  let progress: Double

  var body: some View {
    Canvas { ctx, size in
      let n = max(levels.count, 1), step = size.width / CGFloat(n), played = max(0, min(1, progress))
      for i in 0..<n {
        let v = levels.indices.contains(i) ? levels[i] : 0, h = max(1.5, CGFloat(v) * size.height), x = CGFloat(i) * step
        let on = (Double(i) + 0.5) / Double(n) <= played
        ctx.fill(Path(roundedRect: CGRect(x: x, y: (size.height - h) / 2, width: max(1, step * 0.55), height: h), cornerRadius: 1),
                 with: .color(.white.opacity(on ? 0.95 : 0.4)))
      }
      let px = CGFloat(played) * size.width
      ctx.fill(Path(CGRect(x: min(px, size.width - 1.5), y: 0, width: 1.5, height: size.height)), with: .color(.white))
    }
  }
}

/// Audio › Music.
struct MusicPage: View {
  /// The video, whose Media is Your audio.
  var store: ProjectStore?
  /// A clip of this video's Media onto the lane at the playhead (length, name); Extract audio from a video; a song file
  /// picked from Files, into this video's Media.
  var addClip: ((_ clip: String, _ seconds: Double, _ title: String?) -> Void)?
  var openExtract: (() -> Void)?
  var addDevice: ((URL) -> Void)?
  /// The videos whose sound was extracted to the lane, by clip, with the lane's name for it (Your audio › Extracted).
  var extractedVideos: [String: String] = [:]
  let cancel: () -> Void
  /// Your audio's lists: sounds taken from videos, and songs brought in from Files.
  enum Source: String, CaseIterable {
    case extracted = "Extracted", device = "Device"
    var icon: String { self == .extracted ? "waveform.badge.plus" : "folder" }
    var key: String { rawValue.lowercased() }
    /// The first part of the Media ids of what's listed under it.
    var prefix: String { key + "-" }
  }
  @State private var preview = SongPreview()
  @State private var source = Source.extracted
  @State private var importingSong = false
  @State private var waves: Waveforms?
  /// How long this video's own sounds are, by clip.
  @State private var clipSeconds: [String: Double] = [:]

  /// Your audio: this video's own sounds in the tile chosen.
  private var yourSounds: [ImportedClip] {
    (store?.clips ?? []).filter { c in
      source == .extracted && extractedVideos[c.id] != nil || c.kind == .audio && c.id.hasPrefix(source.prefix)
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      ZStack {
        Text("Music").font(.headline).foregroundStyle(VA.text)
        HStack {
          Button(action: cancel) {
            Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).foregroundStyle(VA.text).frame(width: 44, height: 44)
          }
          .accessibilityLabel("Close")
          .accessibilityIdentifier("music.close")
          Spacer()
        }
      }
      .padding(.horizontal, 8)
      ScrollView {
        LazyVStack(spacing: 0) {
          Text("Your audio").font(.title3.weight(.semibold)).foregroundStyle(VA.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
          yourAudio
        }
      }
    }
    .background(VA.bg.ignoresSafeArea())
    .preferredColorScheme(.dark)
    .task { await measureClips() }
    .onChange(of: source) { preview.stop() }
    .onDisappear { preview.stop() }
  }

  private func length(_ s: Double) -> String { String(format: "%02d:%02d", Int(s) / 60, Int(s) % 60) }

  /// This video's own sounds: Extracted (with Extract audio from video) and Device (songs from Files).
  @ViewBuilder private var yourAudio: some View {
    HStack(spacing: 10) {
      ForEach(Source.allCases, id: \.self) { s in
        Button { source = s } label: {
          VStack(spacing: 6) {
            Image(systemName: s.icon).font(.system(size: 18)).frame(height: 24)
            Text(s.rawValue).font(.caption)
          }
          .foregroundStyle(source == s ? VA.text : VA.dim)
          .frame(maxWidth: .infinity, minHeight: 58)
          .background(VA.card, in: RoundedRectangle(cornerRadius: 8))
          .overlay { if source == s { RoundedRectangle(cornerRadius: 8).strokeBorder(VA.line, lineWidth: 1) } }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(source == s ? .isSelected : [])
        .accessibilityIdentifier("music.yourAudio.\(s.key)")
      }
    }
    .padding(.horizontal, 16)
    Button {
      if source == .device {
        // a UI check (-uiPreview -uiTestPickSong) adds a built-in sound as the song instead of going to Files
        if ProcessInfo.processInfo.arguments.contains("-uiPreview"), ProcessInfo.processInfo.arguments.contains("-uiTestPickSong"), let chime = SoundLibrary.url("chime") { addDevice?(chime) }
        else { importingSong = true }
      } else { openExtract?() }
    } label: {
      Text(source == .device ? "Add a song from Files" : "Extract audio from video")
        .font(.subheadline.weight(.semibold)).foregroundStyle(VA.gold)
        .frame(maxWidth: .infinity).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 22).strokeBorder(VA.gold, lineWidth: 1.2))
    }
    .buttonStyle(.plain)
    .padding(.horizontal, 16).padding(.vertical, 10)
    .accessibilityIdentifier(source == .device ? "music.deviceAdd" : "music.extractFromVideo")
    .fileImporter(isPresented: $importingSong, allowedContentTypes: [.audio]) { result in
      if case .success(let url) = result { addDevice?(url) }
    }
    ForEach(yourSounds) { c in localRow(c) }
    if yourSounds.isEmpty {
      Text(source == .device ? "Songs you bring in from Files show here." : "Sounds taken from videos show here.")
        .font(.subheadline).foregroundStyle(VA.dim).padding(.vertical, 18)
    }
    Text("Your own files are only used in this video.")
      .font(.caption).foregroundStyle(VA.dim).multilineTextAlignment(.center).padding(.horizontal, 24).padding(.vertical, 12)
      .accessibilityIdentifier("music.yourAudio.note")
  }

  private func localRow(_ c: ImportedClip) -> some View {
    let open = preview.openRow == c.id, seconds = clipSeconds[c.id] ?? 0
    return VStack(spacing: 10) {
      HStack(spacing: 12) {
        Button { open ? preview.togglePlay() : preview.open(c.id, url: c.file) } label: {
          Image(systemName: open ? (preview.playing ? "pause.fill" : "play.fill") : "music.note").font(.system(size: 18)).foregroundStyle(VA.text)
            .frame(width: 44, height: 44).background(.white.opacity(0.08), in: Circle())
        }
        .accessibilityLabel((open && preview.playing ? "Pause " : "Play ") + displayName(c))
        .accessibilityIdentifier("music.local.play.\(c.id)")
        VStack(alignment: .leading, spacing: 3) {
          Text(displayName(c)).foregroundStyle(VA.text).lineLimit(1)
          Text(length(seconds)).font(.caption).foregroundStyle(VA.dim)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if open {
          Button { addClip?(c.id, seconds, displayName(c)) } label: {
            Image(systemName: "plus").font(.system(size: 18, weight: .bold)).foregroundStyle(.black).frame(width: 36, height: 36)
          }
          .background(VA.gold.opacity(seconds > 0 ? 1 : 0.4), in: RoundedRectangle(cornerRadius: 8))
          .buttonStyle(.plain)
          .disabled(seconds <= 0)                                // (until its length has been read)
          .accessibilityLabel("Add \(displayName(c))")
          .accessibilityIdentifier("music.local.add.\(c.id)")
        }
      }
      if open {
        HStack(spacing: 10) {
          Text(length(preview.elapsed)).font(.caption.monospacedDigit()).foregroundStyle(VA.text).frame(width: 42, alignment: .leading)
          GeometryReader { g in
            SongWaveform(levels: localLevels(c), progress: seconds > 0 ? preview.elapsed / seconds : 0)
              .contentShape(Rectangle())
              .gesture(DragGesture(minimumDistance: 0).onChanged { v in preview.seek(to: max(0, min(seconds, v.location.x / g.size.width * seconds))) })
          }
          .frame(height: 22)
        }
      }
    }
    .padding(.horizontal, 16).padding(.vertical, open ? 12 : 8)
    .background(open ? VA.card : Color.clear)
  }

  private func displayName(_ c: ImportedClip) -> String {
    if let name = extractedVideos[c.id] { return name }
    if c.id.hasPrefix("extracted-") { return "Extracted \(c.id.dropFirst("extracted-".count))" }
    if c.id.hasPrefix(Source.device.prefix) { return "Song \(c.id.dropFirst(Source.device.prefix.count))" }
    return c.id
  }

  /// A clip's sound as levels for its row.
  private func localLevels(_ c: ImportedClip) -> [Double] {
    guard let peaks = waves?.peaks(c.id), !peaks.values.isEmpty else { return [] }
    let n = peaks.values.count, step = max(1, n / 120)
    return stride(from: 0, to: n, by: step).map { i in Double(peaks.values[i..<min(n, i + step)].max() ?? 0) / 255 }
  }

  private func measureClips() async {
    if waves == nil, let store { waves = Waveforms { [store] clip in store.media[clip] } }
    for c in store?.clips ?? [] where (c.kind == .audio || extractedVideos[c.id] != nil) && clipSeconds[c.id] == nil {
      if let d = try? await AVURLAsset(url: c.file).load(.duration).seconds, d > 0 { clipSeconds[c.id] = d }
    }
  }

}
