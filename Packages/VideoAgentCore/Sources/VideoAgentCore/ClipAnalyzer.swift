// Runs the import-time analysis stages on one clip and writes its files into the project folder, in two passes:
// `prepare` makes the clip ready to edit (what it is, its sound and pauses, which way is up, previews, the editing copy),
// and `readForAI` reads what only the AI uses (what's said, faces, text, what's seen), later and in the background.
// `analyze` does both in one go (va-analyze, and anything else that wants the whole reading at once).
import Foundation
import AVFoundation
import CoreGraphics

public struct AnalysisOptions: Sendable {
  public var proxy = true
  public var transcript = true
  public var faces = true
  public var labels = true
  public var faceStep = 0.25
  public var thumbnails = 3
  public var moments = true
  public var locale: Locale? = nil       // the speech language; nil is English (US)
  /// Leave the AI's readings (transcript, faces, labels, moments) for `readForAI`, so the clip is ready to edit sooner.
  /// Off, `prepare` reads everything (for a video that's only listened to, and needs its words straight away).
  public var aiLater = true
  /// Frames looked at for a face before the full face scan; none with a face skips the scan (FaceTracker.track). 0 always scans.
  public var facePrecheck = 5
  public init() {}
  /// Only what's said: the sound, pauses, a few thumbnails and the transcript, not faces, text,
  /// moments or an editing copy. A 15-minute talk takes seconds instead of minutes.
  public static var listening: AnalysisOptions {
    var o = AnalysisOptions()
    o.proxy = false; o.faces = false; o.labels = false; o.moments = false
    o.aiLater = false
    return o
  }
  /// The AI's readings these options take, in the order they're read.
  func forAI(_ kind: MediaKind) -> [Stage] {
    Stage.forAI.filter {
      switch $0 {
      case .transcript: kind != .photo && transcript
      case .faces: kind == .video && faces
      case .labels: kind != .audio && labels
      case .moments: kind != .audio && moments
      default: false
      }
    }
  }
}

public enum Stage: String, Sendable, CaseIterable {
  case probe, audio, pauses, orientation, thumbnails, faces, labels, moments, transcript, proxy
  /// Ready to edit: what the editor, the timeline and Save need.
  public static let forEditing: [Stage] = [.probe, .audio, .pauses, .orientation, .thumbnails, .proxy]
  /// For the AI, read after every clip is ready to edit. What's said first: captions wait for it.
  public static let forAI: [Stage] = [.transcript, .faces, .labels, .moments]
}

public enum ClipAnalyzer {
  public static func shortID(_ url: URL) -> String {
    let base = url.deletingPathExtension().lastPathComponent
    return base.hasPrefix("IMG_") ? String(base.dropFirst(4)) : base
  }

  /// Both passes in one go. `dir` is the project folder; thumbnails go to `dir/thumbs`, the proxy to `dir/proxies`.
  public static func analyze(_ url: URL, id: String? = nil, into dir: URL, options: AnalysisOptions = AnalysisOptions(),
                             progress: (@Sendable (Stage, Double) -> Void)? = nil) async throws -> ClipAnalysis {
    var o = options
    o.aiLater = false
    return try await prepare(url, id: id, into: dir, options: o, progress: progress)
  }

  /// Ready to edit: the probe, sound, pauses, orientation, thumbnails and editing copy. With `options.aiLater` the AI's
  /// readings are left for `readForAI` and named in `aiPending`; without it they're read here too.
  public static func prepare(_ url: URL, id: String? = nil, into dir: URL, options: AnalysisOptions = AnalysisOptions(),
                             progress: (@Sendable (Stage, Double) -> Void)? = nil) async throws -> ClipAnalysis {
    let id = id ?? shortID(url)
    let kind = MediaKind.of(url)
    let later = options.aiLater ? options.forAI(kind) : []
    var clip: ClipAnalysis
    switch kind {
    case .photo: clip = try analyzePhoto(url, id: id, into: dir, options: options, reading: !options.aiLater)
    case .audio: clip = try await analyzeAudio(url, id: id, options: options, reading: !options.aiLater)
    case .video: clip = try await prepareVideo(url, id: id, into: dir, options: options, progress: progress)
    }
    if !later.isEmpty { clip.aiPending = later.map(\.rawValue) }
    return clip
  }

  /// The AI's readings `clip.aiPending` names (transcript, faces, labels, moments), from the clip's file, on the clip as
  /// `prepare` left it. The answer has them in and nothing pending.
  public static func readForAI(_ clip: ClipAnalysis, from url: URL, options: AnalysisOptions = AnalysisOptions(),
                               progress: (@Sendable (Stage, Double) -> Void)? = nil) async throws -> ClipAnalysis {
    var c = clip
    let stages = clip.pendingForAI
    c.aiPending = nil
    guard !stages.isEmpty else { return c }
    var timings: [String: Double] = [:]
    func timed<T>(_ s: Stage, _ body: () async throws -> T) async rethrows -> T {
      progress?(s, 0)
      let t0 = Date()
      let r = try await body()
      timings[s.rawValue] = ((Date().timeIntervalSince(t0)) * 100).rounded() / 100
      progress?(s, 1)
      return r
    }
    if c.kind == .photo {
      if stages.contains(.labels), let img = PhotoLoader.load(url, maxSide: 1024) {
        c.labels = await timed(.labels) { [LabelReader.ocr(img, sharpness: Frames.sharpness(img))] }
      }
      if stages.contains(.moments), let small = PhotoLoader.load(url, maxSide: 512) {
        c.moments = await timed(.moments) { Moments.photo(small) }
      }
      c.timings.merge(timings) { $1 }
      return c
    }
    let asset = AVURLAsset(url: url)
    if stages.contains(.transcript) {
      let audio = try await AudioDecoder.decodeMono(asset)
      if !audio.samples.isEmpty { await transcribe(&c, audio, options: options, progress: progress) }
    }
    if c.kind == .audio { c.timings.merge(timings) { $1 }; return c }
    let extra = c.orientation?.suggestedExtraRotation ?? 0
    if stages.contains(.faces) {
      let size = CGSize(width: c.media.width, height: c.media.height)
      c.faces = try await timed(.faces) {
        try await FaceTracker.track(asset, displaySize: size, step: options.faceStep, extraRotation: extra, precheck: options.facePrecheck)
      }
    }
    if stages.contains(.labels) {
      let d = c.duration
      c.labels = await timed(.labels) { await LabelReader.read(asset, duration: d, extraRotation: extra) }
    }
    if stages.contains(.moments) {
      let d = c.duration
      c.moments = await timed(.moments) { await Moments.scan(asset, duration: d, extraRotation: extra) }
    }
    c.timings.merge(timings) { $1 }
    return c
  }

  /// What's said, with the pauses labelled by it (its time in the timings). A failed read leaves `transcript_error` there.
  private static func transcribe(_ clip: inout ClipAnalysis, _ audio: MonoAudio, options: AnalysisOptions,
                                 progress: (@Sendable (Stage, Double) -> Void)?) async {
    let id = clip.id, duration = clip.duration
    do {
      let wav = FileManager.default.temporaryDirectory.appendingPathComponent("va_\(id)_\(UUID().uuidString).wav")
      defer { try? FileManager.default.removeItem(at: wav) }
      try AudioDecoder.writeWAV(audio, to: wav)
      progress?(.transcript, 0)
      let t0 = Date()
      let tr = try await Transcriber.transcribe(wav, locale: options.locale ?? Transcriber.defaultLocale, duration: duration) { p in progress?(.transcript, p) }
      clip.timings[Stage.transcript.rawValue] = ((Date().timeIntervalSince(t0)) * 100).rounded() / 100
      progress?(.transcript, 1)
      clip.transcript = tr
      clip.timings["transcript_error"] = nil
      if var p = clip.pauses { Transcriber.label(&p, with: tr); clip.pauses = p }
    } catch {
      clip.timings["transcript_error"] = -1
      FileHandle.standardError.write("transcript failed for \(id): \(error)\n".data(using: .utf8)!)
    }
  }

  private static func prepareVideo(_ url: URL, id: String, into dir: URL, options: AnalysisOptions,
                                   progress: (@Sendable (Stage, Double) -> Void)?) async throws -> ClipAnalysis {
    let asset = AVURLAsset(url: url)
    var timings: [String: Double] = [:]
    func timed<T>(_ s: Stage, _ body: () async throws -> T) async rethrows -> T {
      progress?(s, 0)
      let t0 = Date()
      let r = try await body()
      timings[s.rawValue] = ((Date().timeIntervalSince(t0)) * 100).rounded() / 100
      progress?(s, 1)
      return r
    }

    let (media, duration) = try await timed(.probe) { try await probe(asset) }
    var clip = ClipAnalysis(id: id, source: url.lastPathComponent, duration: duration, media: media)

    let audio = try await timed(.audio) { try await AudioDecoder.decodeMono(asset) }
    let levels = Levels(audio)
    clip.envelope = levels.envelope
    clip.pauses = await timed(.pauses) { PauseMapper.map(levels) }

    let orient = await timed(.orientation) { await Orientation.check(asset, taggedDegrees: media.rotationDegrees, duration: duration) }
    clip.orientation = orient
    let extra = orient.suggestedExtraRotation

    if options.thumbnails > 0 {
      let thumbs = dir.appendingPathComponent("thumbs")
      try FileManager.default.createDirectory(at: thumbs, withIntermediateDirectories: true)
      clip.thumbnails = try await timed(.thumbnails) {
        let times = (0..<options.thumbnails).map { duration * (Double($0) + 0.5) / Double(options.thumbnails) }
        var out: [Thumbnail] = []
        for t in times {
          let img = try await Frames.deliveredStill(asset, at: t, maxSide: 360, extraRotation: extra)
          let name = String(format: "%@_%05.2f.jpg", id, t)
          try Frames.writeJPEG(img, to: thumbs.appendingPathComponent(name), quality: 0.7)
          out.append(Thumbnail(t: (t * 100).rounded() / 100, file: "thumbs/" + name))
        }
        return out
      }
    }
    if !options.aiLater {                       // everything in one go: the AI's readings before the editing copy, as before
      if options.transcript, !audio.samples.isEmpty { await transcribe(&clip, audio, options: options, progress: progress) }
      if options.faces {
        let size = CGSize(width: media.width, height: media.height)
        clip.faces = try await timed(.faces) {
          try await FaceTracker.track(asset, displaySize: size, step: options.faceStep, extraRotation: extra, precheck: options.facePrecheck)
        }
      }
      if options.labels {
        clip.labels = await timed(.labels) { await LabelReader.read(asset, duration: duration, extraRotation: extra) }
      }
      if options.moments {
        clip.moments = await timed(.moments) { await Moments.scan(asset, duration: duration, extraRotation: extra) }
      }
    }
    if options.proxy {
      let proxies = dir.appendingPathComponent("proxies")
      try FileManager.default.createDirectory(at: proxies, withIntermediateDirectories: true)
      try await timed(.proxy) {
        // An HDR clip keeps its full size: the editor plays this file.
        let preset = media.hdr ? AVAssetExportPresetHighestQuality : AVAssetExportPreset1280x720
        do {
          try await ProxyMaker.make(asset, to: proxies.appendingPathComponent("\(id).mp4"), preset: preset, extraRotation: extra) { p in progress?(.proxy, p) }
        } catch where media.hdr && preset != AVAssetExportPreset1280x720 {
          try await ProxyMaker.make(asset, to: proxies.appendingPathComponent("\(id).mp4"), extraRotation: extra) { p in progress?(.proxy, p) }
        }
      }
      clip.proxy = "proxies/\(id).mp4"
    }
    clip.timings.merge(timings) { $1 }
    return clip
  }

  /// A photo: its size, one thumbnail, and (`reading`) the text in it (labels, signs) and what's seen, for the AI.
  static func analyzePhoto(_ url: URL, id: String, into dir: URL, options: AnalysisOptions, reading: Bool = true) throws -> ClipAnalysis {
    guard let size = PhotoLoader.size(url), let img = PhotoLoader.load(url, maxSide: 1024) else { throw RenderError("can't read photo \(url.lastPathComponent)") }
    var clip = ClipAnalysis(id: id, source: url.lastPathComponent, kind: .photo, duration: 0,
                            media: MediaInfo(width: Int(size.width), height: Int(size.height), fps: 0, hdr: false, rotationDegrees: 0, codec: url.pathExtension.lowercased(), audioChannels: 0))
    if options.thumbnails > 0, let small = PhotoLoader.load(url, maxSide: 360) {
      let thumbs = dir.appendingPathComponent("thumbs")
      try FileManager.default.createDirectory(at: thumbs, withIntermediateDirectories: true)
      try Frames.writeJPEG(small, to: thumbs.appendingPathComponent("\(id)_00.00.jpg"), quality: 0.7)
      clip.thumbnails = [Thumbnail(t: 0, file: "thumbs/\(id)_00.00.jpg")]
    }
    if reading, options.labels { clip.labels = [LabelReader.ocr(img, sharpness: Frames.sharpness(img))] }
    if reading, options.moments, let small = PhotoLoader.load(url, maxSide: 512) { clip.moments = Moments.photo(small) }
    return clip
  }

  /// A recording or music: loudness envelope, pauses, and (`reading`) the transcript.
  static func analyzeAudio(_ url: URL, id: String, options: AnalysisOptions, reading: Bool = true) async throws -> ClipAnalysis {
    let asset = AVURLAsset(url: url)
    let (media, duration) = try await probe(asset)
    var clip = ClipAnalysis(id: id, source: url.lastPathComponent, kind: .audio, duration: duration, media: media)
    let audio = try await AudioDecoder.decodeMono(asset)
    let levels = Levels(audio)
    clip.envelope = levels.envelope
    clip.pauses = PauseMapper.map(levels)
    if reading, options.transcript, !audio.samples.isEmpty {
      let wav = FileManager.default.temporaryDirectory.appendingPathComponent("va_\(id)_\(UUID().uuidString).wav")
      defer { try? FileManager.default.removeItem(at: wav) }
      try AudioDecoder.writeWAV(audio, to: wav)
      if let tr = try? await Transcriber.transcribe(wav, locale: options.locale ?? Transcriber.defaultLocale) {
        clip.transcript = tr
        if var p = clip.pauses { Transcriber.label(&p, with: tr); clip.pauses = p }
      } else {
        clip.timings["transcript_error"] = -1
      }
    }
    return clip
  }

  static func probe(_ asset: AVAsset) async throws -> (MediaInfo, Double) {
    let duration = try await asset.load(.duration).seconds
    let v = try await asset.loadTracks(withMediaType: .video).first
    var w = 0, h = 0, fps = 0.0, hdr = false, rot = 0, codec = "none"
    if let v {
      let (size, xf, rate, fds) = try await v.load(.naturalSize, .preferredTransform, .nominalFrameRate, .formatDescriptions)
      let r = CGRect(origin: .zero, size: size).applying(xf)
      w = Int(abs(r.width).rounded()); h = Int(abs(r.height).rounded())
      fps = Double(rate)
      rot = (Int((atan2(xf.b, xf.a) * 180 / .pi).rounded()) + 360) % 360
      hdr = try await v.load(.mediaCharacteristics).contains(.containsHDRVideo)
      if let fd = fds.first {
        let st = CMFormatDescriptionGetMediaSubType(fd)
        codec = String(bytes: [24, 16, 8, 0].map { UInt8((st >> $0) & 0xff) }, encoding: .ascii) ?? "\(st)"
      }
    }
    var ch = 0
    for a in try await asset.loadTracks(withMediaType: .audio) {
      for fd in try await a.load(.formatDescriptions) {
        // Channel layout is independent of the codec: WAV/AIFF PCM, ALAC and other
        // supported recordings have an audio stream description just as AAC does.
        if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd) {
          ch = max(ch, Int(asbd.pointee.mChannelsPerFrame))
        }
      }
    }
    return (MediaInfo(width: w, height: h, fps: (fps * 100).rounded() / 100, hdr: hdr, rotationDegrees: rot, codec: codec, audioChannels: ch), duration)
  }

  public static func rotate(_ img: CGImage, _ extraCW: Int) -> CGImage {
    let r = (extraCW % 360 + 360) % 360
    guard r != 0 else { return img }
    let sw = img.width, sh = img.height
    let (w, h) = r == 180 ? (sw, sh) : (sh, sw)
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue) else { return img }
    ctx.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
    ctx.rotate(by: -CGFloat(r) * .pi / 180)   // CG's y-up space: negative angle = clockwise on screen
    ctx.draw(img, in: CGRect(x: -CGFloat(sw) / 2, y: -CGFloat(sh) / 2, width: CGFloat(sw), height: CGFloat(sh)))
    return ctx.makeImage() ?? img
  }
}
