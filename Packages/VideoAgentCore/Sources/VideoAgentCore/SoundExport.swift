// Save only the sound: the whole edit's mix as an M4A (AAC), the one the video carries. It is the same mix by
// construction: VoiceBuilder makes it (each clip at its own level, the audio lane's tracks, the overlay lane's videos,
// sound effects, voice clean-up, the programme level and the limiter) and ChunkedRender.writeAAC writes it, as they do
// for the file a chunked render lays under its picture. Nothing is drawn, so it takes seconds.
import Foundation
import AVFoundation

public enum SoundExport {
  /// An edit with nothing to hear (no clips, every sound muted, footage with no sound): said plainly, nothing saved.
  public struct NoSound: LocalizedError, Equatable {
    public init() {}
    public var errorDescription: String? { "This video has no sound to save." }
  }

  /// A clip the mix needs has no file here: in the words the editor's Save uses.
  public struct MissingClip: LocalizedError, Equatable {
    public let clip: String
    public var errorDescription: String? { "\(clip) couldn't be read. Replace it with another clip." }
  }

  public struct Report: Equatable, Sendable {
    /// The file's length: the edit's.
    public var seconds: Double
    /// The mix's loudness, as a render of the video reports it.
    public var lufs: Double
    public var bytes: Int64
    public init(seconds: Double, lufs: Double, bytes: Int64) { self.seconds = seconds; self.lufs = lufs; self.bytes = bytes }
  }

  /// About how many bytes the sound of `seconds` comes to (192 kb/s AAC; an M4A's own bookkeeping is a few kilobytes).
  public static func estimatedBytes(seconds: Double) -> Int64 {
    guard seconds > 0 else { return 0 }
    return Int64((Double(ExportSettings.audioBitsPerSecond) * seconds / 8).rounded())
  }

  /// "240 KB" under a megabyte (a sound file is small: "0.2 MB" says little), then as a video's size reads.
  public static func sizeText(_ bytes: Int64) -> String {
    bytes < 1_000_000 ? "\(max(1, Int((Double(bytes) / 1000).rounded()))) KB" : ExportSettings.sizeText(bytes)
  }

  /// Bytes the sound file needs free while it's written: the estimate, a tenth over, and a megabyte for the file's
  /// bookkeeping.
  public static func spaceNeeded(seconds: Double) -> Int64 {
    Int64(Double(estimatedBytes(seconds: seconds)) * 1.1) + 1_000_000
  }

  /// The edit's mix written to `url` as an M4A: 48 kHz stereo (left and right as the video's) at 192 kb/s, as long
  /// as the edit. Throws `NoSound` when there is nothing to hear; a write that stops (cancelled, out of room) leaves no
  /// part of its file.
  @discardableResult
  public static func write(_ doc: EditDocument, media: [String: URL], to url: URL) async throws -> Report {
    let doc = doc.resolvingPhotos(media)          // as a chunked render reads the edit
    // The sources the mix reads (VoiceBuilder: the clips heard, the tracks heard), each with its file
    let heard = Set(doc.pieces.filter { doc.audio.muteClips != true && (($0.gainDb ?? 0) > -60 || $0.keyframes?.contains { ($0.volume ?? -96) > -60 } == true) }.map(\.clip))
      .union(doc.audio.tracks.filter(\.heard).map(\.clip))
    if let missing = heard.sorted().first(where: { media[$0] == nil }) { throw MissingClip(clip: missing) }
    let renderer = Renderer(doc, media: media)
    let voice = try await VoiceBuilder(doc: doc, asset: { try renderer.asset($0) }).build()
    // as long as the edit (the video's sound stops with its picture, the edit's length to the nearest frame:
    // ChunkedRender.join)
    let length = min(voice.samples.count, voice.right.count, Int((doc.duration * 48_000).rounded()))
    let samples = length < voice.samples.count ? Array(voice.samples[..<length]) : voice.samples
    let right = length < voice.right.count ? Array(voice.right[..<length]) : voice.right
    guard samples.contains(where: { $0 != 0 }) || right.contains(where: { $0 != 0 }) else { throw NoSound() }
    try Task.checkCancellation()
    do {
      try await ChunkedRender.writeAAC(samples, right: right, to: url)
      try Task.checkCancellation()
    } catch {
      try? FileManager.default.removeItem(at: url)
      throw error
    }
    let bytes = Int64((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0)
    return Report(seconds: Double(samples.count) / 48_000, lufs: (voice.lufs * 10).rounded() / 10, bytes: bytes)
  }
}
