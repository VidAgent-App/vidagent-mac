// The audio clips' waveforms on the timeline: each source's peaks (VideoAgentCore's AudioPeaks) read once, off the main
// thread, and kept in the caches, so opening the editor again doesn't read them again.
import SwiftUI
import AVFoundation
import CryptoKit
import VideoAgentCore

@MainActor @Observable
final class Waveforms {
  /// What's been read, by clip (a Media id, or SoundLibrary.clip's "sound:<name>").
  private(set) var read: [String: AudioPeaks] = [:]
  /// True independent unnormalized stereo L/R peaks for broadcast dBFS metering, by clip.
  private(set) var stereoRead: [String: StereoMeterPeaks] = [:]
  @ObservationIgnored private var asked = Set<String>()
  @ObservationIgnored private var askedStereo = Set<String>()
  @ObservationIgnored private let file: @MainActor (String) -> URL?
  /// Cap concurrent uncached PCM waveform decodes so opening a large Media Bin with 15+ long WAV files doesn't
  /// saturate every CPU core alongside background clip analysis and preview playback.
  static let maxConcurrentDecodes = 2
  private enum DecodeJob {
    case mono(clip: String, url: URL)
    case stereo(clip: String, url: URL)
  }
  @ObservationIgnored private var pendingDecodes: [DecodeJob] = []
  @ObservationIgnored private var activeDecodes = 0

  init(file: @escaping @MainActor (String) -> URL?) { self.file = file }

  /// A clip's peaks, nil while they're being read (or when its sound can't be).
  /// Pure on `@MainActor` / `View.body`: disk cache lookups and `@Observable` writes always run asynchronously off the render pass.
  func peaks(_ clip: String) -> AudioPeaks? {
    if let p = read[clip] { return p }
    guard !asked.contains(clip), let url = file(clip) else { return nil }
    asked.insert(clip)
    // Check disk cache off the main thread at high priority so cached `.peaks` appear without waiting behind slow uncached decodes.
    Task.detached(priority: .userInitiated) { [weak self] in
      if let cached = Self.loadCachedMono(url) {
        await MainActor.run { self?.read[clip] = cached }
        return
      }
      await MainActor.run {
        guard let self else { return }
        self.pendingDecodes.append(.mono(clip: clip, url: url))
        self.pumpDecodes()
      }
    }
    return nil
  }

  /// Independent unnormalized stereo L/R meter peaks for `clip`, nil while loading.
  /// Pure on `@MainActor` / `View.body`: never runs disk I/O or mutates `@Observable` state synchronously during view evaluation.
  func stereoMeters(_ clip: String) -> StereoMeterPeaks? {
    if let s = stereoRead[clip] { return s }
    guard !askedStereo.contains(clip), let url = file(clip) else { return nil }
    askedStereo.insert(clip)
    Task.detached(priority: .userInitiated) { [weak self] in
      if let cached = Self.loadCachedStereo(url) {
        await MainActor.run { self?.stereoRead[clip] = cached }
        return
      }
      await MainActor.run {
        guard let self else { return }
        self.pendingDecodes.append(.stereo(clip: clip, url: url))
        self.pumpDecodes()
      }
    }
    return nil
  }

  private func pumpDecodes() {
    while activeDecodes < Self.maxConcurrentDecodes, !pendingDecodes.isEmpty {
      let job = pendingDecodes.removeFirst()
      activeDecodes += 1
      Task { [weak self] in
        switch job {
        case .mono(let clip, let url):
          let p = await Self.load(url)
          guard let self else { return }
          if let p { self.read[clip] = p }
          self.activeDecodes = max(0, self.activeDecodes - 1)
          self.pumpDecodes()
        case .stereo(let clip, let url):
          let s = await Self.loadStereo(url)
          guard let self else { return }
          if let s { self.stereoRead[clip] = s }
          self.activeDecodes = max(0, self.activeDecodes - 1)
          self.pumpDecodes()
        }
      }
    }
  }

  nonisolated private static func loadCachedMono(_ url: URL) -> AudioPeaks? {
    let cache = path(url)
    guard let data = try? Data(contentsOf: cache) else { return nil }
    return AudioPeaks(values: [UInt8](data))
  }

  nonisolated private static func loadCachedStereo(_ url: URL) -> StereoMeterPeaks? {
    let cache = path(url, ext: ".stereopeaks")
    guard let data = try? Data(contentsOf: cache) else { return nil }
    return StereoMeterPeaks(serialized: data)
  }

  /// From the caches, or read from the file and kept there.
  nonisolated private static func load(_ url: URL) async -> AudioPeaks? {
    let cache = path(url)
    if let data = try? Data(contentsOf: cache) { return AudioPeaks(values: [UInt8](data)) }
    let work = Task.detached(priority: .utility) { try? await AudioPeaks.read(AVURLAsset(url: url)) }
    guard let peaks = await work.value else { return nil }
    try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? Data(peaks.values).write(to: cache, options: .atomic)
    return peaks
  }

  /// Stereo meter cache loader: reads true unnormalized L/R full-scale peaks once per file.
  nonisolated private static func loadStereo(_ url: URL) async -> StereoMeterPeaks? {
    let cache = path(url, ext: ".stereopeaks")
    if let data = try? Data(contentsOf: cache), let decoded = StereoMeterPeaks(serialized: data) {
      return decoded
    }
    let work = Task.detached(priority: .utility) { try? await StereoMeterPeaks.read(AVURLAsset(url: url)) }
    guard let stereo = await work.value else { return nil }
    try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
    try? stereo.serialized.write(to: cache, options: .atomic)
    return stereo
  }

  /// Named by the file (its path, size and date).
  nonisolated private static func path(_ file: URL, ext: String = ".peaks") -> URL {
    let folder = AppFolders.caches.appendingPathComponent("timeline-waveforms", isDirectory: true)
    let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
    let id = "\(file.path)|\(values?.fileSize ?? 0)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
    let hash = SHA256.hash(data: Data(id.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    return folder.appendingPathComponent(hash + ext)
  }
}

/// The desktop timeline's waveform: thin evenly spaced vertical bars standing on the bottom edge (or mirrored about the
/// middle), one per `step` points, so pauses and syllables read at a glance. `gain` is the clip's volume (0…2, 1 as
/// recorded): the bars grow and shrink with it, half the height at 1. `originX` is the stretch's left edge in block
/// points, so bars of stretches drawn separately (one per strip page) stay on one grid as the timeline scrolls.
struct WaveformBars: Shape {
  let peaks: AudioPeaks
  /// The source second at the shape's left edge, and how many seconds a point is.
  let from: Double
  let perPoint: Double
  var gain: Double = 1
  var originX: CGFloat = 0
  var fromBottom = true
  static let barWidth: CGFloat = 1.35
  static let step: CGFloat = 2.4

  /// Precomputed perceptual speech loudness curve for raw 0…255 peak bytes (eliminates thousands of `pow()` calls per scroll page).
  private static let curvedLevelLUT: [CGFloat] = (0..<256).map { b in
    let raw = Double(b) / 255.0
    return raw < 0.012 ? 0 : CGFloat(pow(min(1.0, raw), 0.62))
  }

  private final class CachedCGPath: NSObject {
    let path: CGPath
    init(_ path: CGPath) { self.path = path }
  }

  private static let pathCache: NSCache<NSString, CachedCGPath> = {
    let c = NSCache<NSString, CachedCGPath>()
    c.countLimit = 240
    return c
  }()

  private func cacheKey(in r: CGRect) -> NSString? {
    guard from.isFinite, perPoint.isFinite, gain.isFinite, originX.isFinite,
          r.minX.isFinite, r.minY.isFinite, r.width.isFinite, r.height.isFinite,
          abs(from) < 1e7, abs(originX) < 1e7, r.width < 1e6, r.height < 1e6 else { return nil }
    let vals = peaks.values
    let n = vals.count
    var sig: UInt64 = UInt64(n) &* 0x9E3779B97F4A7C15
    var sum: UInt64 = 0
    if n > 0 {
      let stride = max(1, n / 64)
      var idx = 0
      while idx < n {
        let b = UInt64(vals[idx])
        sig = (sig ^ b) &* 0x100000001B3
        sum &+= b &* UInt64(idx &+ 1)
        idx += stride
      }
      sig = (sig ^ UInt64(vals[n - 1])) &* 0x100000001B3
    }
    let f = Int((from * 10000).rounded())
    let ppBits = perPoint.bitPattern
    let gn = Int((gain * 1000).rounded())
    let ox = Int((originX * 100).rounded())
    let rx = Int((r.minX * 10).rounded())
    let ry = Int((r.minY * 10).rounded())
    let rw = Int((r.width * 10).rounded())
    let rh = Int((r.height * 10).rounded())
    return "\(sig):\(sum):\(n):\(peaks.rate)|\(f)|\(ppBits)|\(gn)|\(ox)|\(rx),\(ry),\(rw)x\(rh)|\(fromBottom ? 1 : 0)" as NSString
  }

  func path(in r: CGRect) -> Path {
    guard r.width > 0, r.height > 0 else { return Path() }
    let key: NSString? = cacheKey(in: r)
    if let key, let cached = Self.pathCache.object(forKey: key) {
      return Path(cached.path)
    }
    let cg = CGMutablePath()
    let step = Self.step, bar = Self.barWidth
    let reach = fromBottom ? r.height * 0.72 : r.height * 0.46
    let g = CGFloat(min(2, max(0, gain)))
    let scale = reach * g
    let maxH = fromBottom ? r.height : r.height / 2
    let stepTime = Double(step) * perPoint
    // the first bar on the shared grid at or after this stretch's left edge
    let phase = originX.truncatingRemainder(dividingBy: step)
    var x: CGFloat = phase == 0 ? 0 : step - phase
    while x < r.width {
      let loT = from + Double(x) * perPoint
      let hiT = loT + stepTime
      let curved = Self.curvedLevelLUT[Int(peaks.maxByte(from: loT, to: max(loT + 0.001, hiT)))]
      let h = min(maxH, max(1, curved * scale))
      let rect = fromBottom
        ? CGRect(x: x, y: r.maxY - h, width: bar, height: h)
        : CGRect(x: x, y: r.midY - h, width: bar, height: h * 2)
      cg.addRect(rect)
      x += step
    }
    if let key, let immutable = cg.copy() {
      Self.pathCache.setObject(CachedCGPath(immutable), forKey: key)
      return Path(immutable)
    }
    return Path(cg)
  }
}

/// A clip's sound along a stretch of its block: mirrored about the middle (a song, an extracted sound), or standing on
/// the bottom edge (Text to audio's).
struct WaveformShape: Shape {
  let peaks: AudioPeaks
  /// The source second at the shape's left edge, and how many seconds a point is.
  let from: Double
  let perPoint: Double
  var fromBottom = false

  func path(in r: CGRect) -> Path {
    let step: CGFloat = 2, mid = r.midY, reach = fromBottom ? r.height * 0.5 : r.height * 0.42
    var tops: [CGPoint] = [], lows: [CGPoint] = []
    var x: CGFloat = 0
    while x <= r.width {
      let a = from + Double(x) * perPoint, h = CGFloat(peaks.level(from: a, to: a + Double(step) * perPoint)) * reach
      let shown = max(0.5, h)
      if fromBottom { tops.append(CGPoint(x: x, y: r.maxY - shown)) }
      else { tops.append(CGPoint(x: x, y: mid - shown)); lows.append(CGPoint(x: x, y: mid + shown)) }
      x += step
    }
    var p = Path()
    guard let first = tops.first, let last = tops.last else { return p }
    p.move(to: CGPoint(x: first.x, y: fromBottom ? r.maxY : mid))
    tops.forEach { p.addLine(to: $0) }
    if fromBottom { p.addLine(to: CGPoint(x: last.x, y: r.maxY)) }
    else { lows.reversed().forEach { p.addLine(to: $0) } }
    p.closeSubpath()
    return p
  }
}
