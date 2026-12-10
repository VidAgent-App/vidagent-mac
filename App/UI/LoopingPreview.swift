// A preview video on this device, muted and looping. With Reduce Motion on it holds its first frame instead, and starts
// or stops if the setting changes while it's on screen.
import SwiftUI
import AVFoundation

struct LoopingPreview: UIViewRepresentable {
  let url: URL
  /// Heard as well as seen: a template's page, whose music is part of what it is. Everything else loops silently.
  var sound = false
  func makeUIView(context: Context) -> PlayerView { PlayerView() }
  func updateUIView(_ v: PlayerView, context: Context) { v.play(url, still: context.environment.accessibilityReduceMotion, sound: sound) }
  static func dismantleUIView(_ v: PlayerView, coordinator: ()) { v.stop() }

  final class PlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var player: AVQueuePlayer?, looper: AVPlayerLooper?, current: URL?, still = false
    override init(frame: CGRect) {
      super.init(frame: frame)
      backgroundColor = UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1)
      (layer as! AVPlayerLayer).videoGravity = .resizeAspectFill
    }
    required init?(coder: NSCoder) { fatalError() }
    private var sound = false
    func play(_ url: URL, still: Bool = false, sound: Bool = false) {
      if still != self.still { self.still = still; if let player { still ? player.pause() : player.play() } }
      if sound != self.sound {
        self.sound = sound
        player?.isMuted = !sound
        if sound { try? AVAudioSession.sharedInstance().setCategory(.playback) }
      }
      guard url != current else { return }
      current = url
      let item = AVPlayerItem(url: url)
      let p = AVQueuePlayer(); p.isMuted = !self.sound; p.preventsDisplaySleepDuringVideoPlayback = false
      looper = AVPlayerLooper(player: p, templateItem: item)
      (layer as! AVPlayerLayer).player = p
      player = p; if !self.still { p.play() }
    }
    func stop() { current = nil; player?.pause(); looper = nil; player = nil; (layer as! AVPlayerLayer).player = nil }
  }
}
