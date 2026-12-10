// Explore › Skills makes a remade copy of each clip instead of changing it: the copy goes into the project beside
// the original (ProjectStore.addRemade) and the video uses it in the original's place. All of it runs on the device.
import Foundation
import AVFoundation
import UIKit
import VideoAgentCore

enum SkillRemake {
  struct Failure: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
  }

  /// A clip's display size (rotation applied) and length; a photo counts as 3 seconds.
  /// `file` is the version to work from (a remade copy, or the clip itself); `turn` is the orientation fix it needs.
  @MainActor static func info(_ clip: ImportedClip, store: ProjectStore, file: URL, turn: Int) async throws -> (size: CGSize, duration: Double) {
    let own = file == clip.file ? store.analysis(for: clip.id) : nil
    var seconds = clip.kind == .photo ? 3.0 : own?.duration ?? 0
    var size = CGSize(width: 1080, height: 1920)
    if let info = own?.media, info.width > 0, info.height > 0 {
      size = CGSize(width: info.width, height: info.height)
    } else if clip.kind == .photo, let image = UIImage(contentsOfFile: file.path) {
      size = image.size
    } else {
      let asset = AVURLAsset(url: file)
      if seconds <= 0 { seconds = try await asset.load(.duration).seconds }
      if let track = try await asset.loadTracks(withMediaType: .video).first {
        let natural = try await track.load(.naturalSize), transform = try await track.load(.preferredTransform)
        let turned = natural.applying(transform)
        size = CGSize(width: abs(turned.width), height: abs(turned.height))
      }
    }
    guard seconds.isFinite, seconds > 0 else { throw Failure("This clip has no frames to work with.") }
    if abs(turn) % 180 == 90 { size = CGSize(width: size.height, height: size.width) }
    return (size, seconds)
  }

  /// Voice Enhance: the clip's sound cleaned at `strength` (mono, 48 kHz), its picture copied untouched.
  static func voice(_ file: URL, kind: MediaKind, name: String, strength: Double,
                    progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
    let audio = try await AudioDecoder.decodeMono(AVURLAsset(url: file), sampleRate: 48_000)
    guard !audio.samples.isEmpty else { throw Failure("This clip has no sound to enhance.") }
    let clean = try await VoiceEnhancer.shared.enhance(audio.samples, progress: progress)
    let mixed = try VoiceEnhanceMix.blend(original: audio.samples, enhanced: clean, strength: strength)
    let folder = try scratch()
    let wav = folder.appendingPathComponent("\(name).wav")
    try AudioDecoder.writeWAV(.init(sampleRate: 48_000, samples: mixed), to: wav)
    if kind == .audio { return wav }
    let out = folder.appendingPathComponent("\(name).mov")
    try await mux(picture: file, sound: wav, to: out)
    try? FileManager.default.removeItem(at: wav)
    return out
  }

  /// Remove background: the clip drawn by the renderer with `setting` behind the person, keeping its own sound.
  /// `media` maps the clip's id (and a background photo's) to the files to draw from.
  @MainActor static func background(_ clip: ImportedClip, kind: MediaKind, name: String, setting: [String: Any],
                                    store: ProjectStore, media: [String: URL], turn: Int, size: CGSize, duration: Double,
                                    progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
    let width = max(2, Int(size.width / 2) * 2), height = max(2, Int(size.height / 2) * 2)
    let fps = min(60, max(24, (store.analysis(for: clip.id)?.media.fps ?? 30).rounded()))
    let json: [String: Any] = ["format": ["width": width, "height": height, "fps": fps],
                               "pieces": [["clip": clip.id, "in": 0, "out": duration]],
                               "clipBackgrounds": [clip.id: setting]]
    var doc = try store.editDocument(data: JSONSerialization.data(withJSONObject: json))
    doc.clips[clip.id] = .init(rotate: turn)
    let folder = try scratch()
    if kind == .photo {
      let image = try await Renderer.offMain { try await Renderer(doc, media: media).frame(at: 0, scale: 1) }
      guard let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.92) else { throw Failure("Couldn't save the photo.") }
      let out = folder.appendingPathComponent("\(name).jpg")
      try jpeg.write(to: out)
      return out
    }
    let picture = folder.appendingPathComponent("\(name)-picture.mp4")
    var options = RenderOptions()
    options.audio = false
    options.bitrate = min(60_000_000, max(16_000_000, Int(Double(width * height) * fps * 0.12)))
    let renderOptions = options, source = media[clip.id] ?? clip.file
    _ = try await Renderer.offMain {
      try await Renderer(doc, media: media).render(to: picture, options: renderOptions) { progress($0) }
    }
    let out = folder.appendingPathComponent("\(name).mov")
    try await mux(picture: picture, sound: source, to: out)
    try? FileManager.default.removeItem(at: picture)
    return out
  }

  /// One file from the picture of one and the sound of another, both copied as they are.
  static func mux(picture: URL, sound: URL, to out: URL) async throws {
    let composition = AVMutableComposition()
    let video = AVURLAsset(url: picture), audio = AVURLAsset(url: sound)
    guard let track = try await video.loadTracks(withMediaType: .video).first,
          let picked = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
    else { throw Failure("This clip has no picture.") }
    let range = try await track.load(.timeRange)
    try picked.insertTimeRange(range, of: track, at: range.start)
    picked.preferredTransform = try await track.load(.preferredTransform)
    if let soundTrack = try await audio.loadTracks(withMediaType: .audio).first,
       let heard = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
      let soundRange = try await soundTrack.load(.timeRange)
      let end = min(soundRange.end, range.end)
      if end > soundRange.start {
        try heard.insertTimeRange(CMTimeRange(start: soundRange.start, end: end), of: soundTrack, at: soundRange.start)
      }
    }
    try? FileManager.default.removeItem(at: out)
    // Passthrough keeps the picture exactly; a sound the movie can't carry as-is falls back to a re-encode.
    for preset in [AVAssetExportPresetPassthrough, AVAssetExportPresetHighestQuality] {
      guard let export = AVAssetExportSession(asset: composition, presetName: preset) else { continue }
      do { try await export.export(to: out, as: .mov); return }
      catch { try? FileManager.default.removeItem(at: out); if preset == AVAssetExportPresetHighestQuality { throw error } }
    }
    throw Failure("Couldn't save the remade clip.")
  }

  /// "IMG_0487" + "voice" → "IMG_0487-voice" (the project keeps its id unique).
  static func name(_ file: URL, suffix: String) -> String {
    var stem = file.deletingPathExtension().lastPathComponent
    if stem.hasSuffix("-\(suffix)") { stem = String(stem.dropLast(suffix.count + 1)) }   // remade again: not "-voice-voice"
    return "\(stem)-\(suffix)"
  }

  private static func scratch() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("remake-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }
}
