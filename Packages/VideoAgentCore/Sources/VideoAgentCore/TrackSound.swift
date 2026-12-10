// A sound on the audio lane as it's heard: the part of its file it plays, at its Speed (the pitch kept, or following the
// speed with Change audio pitch), then through its voice filter. The render does this in VoiceBuilder on the whole
// source (cleaned first, with Reduce noise or Isolate voice); the preview makes the same part into a file with `part`
// (TimelinePreview's FilteredVoice), from the same cleaned sound, so both play the same samples.
import AVFoundation
import Foundation

public enum TrackSound {
  /// `samples` (source seconds) played `rate` times as fast, exactly `length` timeline seconds long: the stretch a clip's
  /// own Speed uses (TimeStretch: Apple's time-pitch, two passes past 10x), then cut or padded to the sample.
  public static func stretch(_ samples: [Float], rate: Double, changePitch: Bool, length: Double, sampleRate sr: Double) throws -> [Float] {
    var out = rate == 1 || samples.isEmpty ? samples : try TimeStretch.stretch(samples, rate: rate, sampleRate: sr, changePitch: changePitch)
    let want = max(0, Int((length * sr).rounded()))
    if out.count > want { out.removeLast(out.count - want) } else if out.count < want, !out.isEmpty { out += [Float](repeating: 0, count: want - out.count) }
    return out
  }

  /// Track `t`'s sound from `file` (its clip, or its cleaned sound) as it plays for `length` timeline seconds from its
  /// start: mono 48 kHz, its speed and its voice filter on. Empty when the file has no sound there.
  public static func part(_ file: URL, srcIn: Double, length: Double, speed: Double, changePitch: Bool, filter: VoiceFilter?) async throws -> [Float] {
    let sr = 48_000.0
    let range = CMTimeRange(start: CMTime(seconds: srcIn, preferredTimescale: 48_000), duration: CMTime(seconds: length * speed, preferredTimescale: 48_000))
    var samples = try await AudioDecoder.decodeMonoOwnLevel(AVURLAsset(url: file), sampleRate: sr, timeRange: range).samples   // (as the save reads it)
    try Task.checkCancellation()
    if speed != 1, !samples.isEmpty { samples = try stretch(samples, rate: speed, changePitch: changePitch, length: length, sampleRate: sr) }
    if let filter, !samples.isEmpty { samples = try VoiceFilters.apply(samples, sampleRate: sr, filter: filter) }
    return samples
  }
}
