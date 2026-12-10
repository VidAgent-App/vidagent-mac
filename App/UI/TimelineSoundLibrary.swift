// Plays one sound at a time, and draws a sound row for audio preview and search.
import SwiftUI
import AVFoundation

/// Plays one sound at a time, for audio preview and search.
@MainActor @Observable
final class FXPlayer {
  private(set) var playing: String?
  @ObservationIgnored private var player: AVPlayer?
  @ObservationIgnored private var ended: NSObjectProtocol?

  /// Tapped again, it stops; played to the end, it can be tapped to play again.
  func toggle(_ id: String, url: URL?) {
    if playing == id { stop(); return }
    stop()
    guard let url else { return }
    let p = AVPlayer(url: url)
    p.play()
    player = p
    ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated { self?.stop() }
    }
    playing = id
  }

  func stop() {
    player?.pause(); player = nil
    if let ended { NotificationCenter.default.removeObserver(ended) }
    ended = nil
    playing = nil
  }
}

/// A sound row: its note, name and length (the note a moving waveform while it plays), optional bookmark and +.
struct FXRow: View {
  let title: String
  let seconds: Double
  let playing: Bool
  let favorite: Bool
  /// The + button's accessibility identifier.
  let id: String
  let play: () -> Void
  let bookmark: (() -> Void)?
  let add: () -> Void

  var body: some View {
    HStack(spacing: 10) {
      Button(action: play) {
        HStack(spacing: 10) {
          Image(systemName: playing ? "waveform" : "music.note").font(.system(size: 15)).foregroundStyle(playing ? VA.gold : VA.text)
            .symbolEffect(.variableColor.iterative, isActive: playing)
            .frame(width: 22)
          Text(title).foregroundStyle(VA.text).lineLimit(1)
          Spacer(minLength: 4)
          Text(TimelineEditor.clock(seconds.rounded(.up))).font(.caption.monospacedDigit()).foregroundStyle(VA.dim)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Play \(title)")
      if let bookmark {
        Button(action: bookmark) {
          Image(systemName: favorite ? "bookmark.fill" : "bookmark").font(.body).foregroundStyle(VA.text).frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(favorite ? "Remove \(title) from Favorites" : "Add \(title) to Favorites")
        .accessibilityIdentifier(id + ".favorite")
      }
      Button(action: add) {
        Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(VA.gold).frame(width: 34, height: 34)
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Add \(title)")
      .accessibilityIdentifier(id)
    }
    .padding(.horizontal, 14).padding(.vertical, 6)
  }
}
