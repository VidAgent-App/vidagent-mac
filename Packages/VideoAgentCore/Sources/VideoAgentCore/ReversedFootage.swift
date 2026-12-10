// Reverse: a piece whose `reverse` is set plays its footage backwards, its last frame first, picture and sound. Its
// `in`, `out` and every time on it stay the footage's own; only the mapping is mirrored (EditDocument.Piece.source(at:)),
// so speed, curves, trims, splits and everything keyed by footage time keep working as they are.
//
// AVFoundation only reads footage forwards: a composition can't play a range backwards, and reading a long-GOP file one
// frame back at a time decodes up to a whole group of pictures per frame. So a reversed piece's picture is read from a
// reversed copy of the stretch it uses, made on the device: the frames of footage A…B written last first, each where its
// mirror falls (the original frame [p, p+d) at copy time B − p − d, exact in the track's own timescale), so copy time r
// shows what source time B − r does, frame for frame, read forwards like any footage. The copy has no sound: the render
// reverses the clip's samples itself (VoiceBuilder) and the preview plays a WAV of them reversed.
//
// A copy is named by its clip, its source file (MediaFingerprint.shortID: a file replaced or swapped for a remade copy
// is never read through a copy of the old one) and the stretch it covers, and kept beside the project's media (the app's
// `reversed/` folder) as a media entry, `reversed:<name>`, so every renderer finds it. Pieces of the same clip share a
// copy that covers them (it's keyed by footage time, so it's right for each). A stretch takes the whole clip up to a
// minute and otherwise the footage used with room each side, so a trim outwards usually still finds it; past that a new
// copy is made. A renderer handed an edit whose copies aren't made makes them first (Renderer.prepareReversed). Making a
// copy never deletes another: copies go only in a tidy (tidy(_:keeping:clips:)) at a safe moment, given every copy still
// needed (the editor's, as it closes: its cut, its undo history, the saved edit), so a copy an edit still plays from is
// never deleted while it's made or rendered (an export with four far-apart pieces of a long clip, each its own copy,
// used to lose the first while making the fourth).
import AVFoundation
import CryptoKit
import Foundation

public enum ReversedFootage {
  /// The media keys copies are kept under start with this.
  public static let prefix = "reversed:"

  /// A copy: its media key, and the stretch of the source it answers for (source seconds): its frames end at `to` (the
  /// end of the last, what its times are mirrored in); it covers `from`…`reach`, which can reach past its frames where
  /// the clip has none (a picture that starts late or ends early: there a reader holds the nearest frame, as it does
  /// reading the clip itself).
  public struct Copy: Equatable, Sendable {
    public let key: String
    public let from: Double, to: Double
    public var reach: Double
    public init(key: String, from: Double, to: Double, reach: Double? = nil) { self.key = key; self.from = from; self.to = to; self.reach = max(to, reach ?? to) }
    /// The copy's time showing source time `s` (and back: it's its own inverse).
    public func time(_ s: Double) -> Double { to - s }
    public func covers(_ a: Double, _ b: Double) -> Bool { from <= a + 0.0005 && reach >= b - 0.0005 }
    /// Where a composition reads a reversed piece of footage a…b from this copy, as the render reads it frame by frame
    /// (its copy time clamped to the copy's first frame): first `hold` seconds of the copy's first frame held (the
    /// footage after its last frame, where a clip's sound runs past its picture), then `length` seconds of the copy from
    /// `start`. Never a time before the copy's start, which a composition refuses (-12780).
    public func placement(a: Double, b: Double) -> (hold: Double, start: Double, length: Double) {
      let start = time(b), span = max(0, b - a)
      guard start < 0 else { return (0, start, span) }
      let hold = min(span, -start)
      return (hold, 0, span - hold)
    }
  }

  /// A file name's stem for a copy of `clip` from the file `source`, its frames ending at `to`, covering `from`…`reach`.
  static func stem(clip: String, source: String, from: Double, to: Double, reach: Double? = nil) -> String {
    "\(clipID(clip))~\(source)~\(micro(from))-\(micro(to))" + (reach.map { $0 > to + 1e-6 ? "~\(micro($0))" : "" } ?? "")
  }
  static func clipID(_ clip: String) -> String {
    SHA256.hash(data: Data(clip.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
  }
  static func micro(_ s: Double) -> String { String(Int64((s * 1_000_000).rounded())) }

  /// Reads a copy's stretch from its media key.
  static func parse(_ key: String) -> (clip: String, source: String, from: Double, to: Double, reach: Double)? {
    guard key.hasPrefix(prefix) else { return nil }
    let parts = key.dropFirst(prefix.count).split(separator: "~")
    guard parts.count == 3 || parts.count == 4 else { return nil }
    let range = parts[2].split(separator: "-")
    guard range.count == 2, let a = Int64(range[0]), let b = Int64(range[1]), b > a else { return nil }
    let reach = parts.count == 4 ? Int64(parts[3]).map { Double($0) / 1_000_000 } : nil
    if parts.count == 4 && reach == nil { return nil }
    return (String(parts[0]), String(parts[1]), Double(a) / 1_000_000, Double(b) / 1_000_000, max(Double(b) / 1_000_000, reach ?? 0))
  }

  /// The copy in `media` that a reversed piece of `clip` showing `a`…`b` plays from: made from the clip's current file,
  /// covering its footage (the smallest such). Nil when there's none yet.
  public static func copy(clip: String, a: Double, b: Double, media: [String: URL]) -> Copy? {
    guard let file = media[clip] else { return nil }
    let id = clipID(clip), source = MediaFingerprint.shortID(file)
    return media.keys.compactMap { k -> Copy? in
      guard let p = parse(k), p.clip == id, p.source == source else { return nil }
      let c = Copy(key: k, from: p.from, to: p.to, reach: p.reach)
      return c.covers(a, b) ? c : nil
    }.min { $0.to - $0.from < $1.to - $1.from }
  }

  /// The copy for a piece (nil for one that plays forwards, or with no copy yet).
  public static func copy(for p: EditDocument.Piece, media: [String: URL]) -> Copy? {
    p.reversed ? copy(clip: p.clip, a: p.in, b: p.out, media: media) : nil
  }

  /// Lays `source` of `track` into `video` at `at`, after its first frame held `hold` (a reversed piece ending past its
  /// copy's last frame: Copy.placement), so the whole takes `source`'s duration, as an insert of it would. The preview's
  /// way of reading a reversed piece from its copy, frame for frame what the render reads.
  public static func insertPicture(_ video: AVMutableCompositionTrack, _ track: AVAssetTrack, _ source: CMTimeRange, hold: CMTime, at: CMTime) throws {
    guard hold > .zero else { try video.insertTimeRange(source, of: track, at: at); return }
    let hold = CMTimeMinimum(hold, source.duration)
    let blink = CMTime(value: 1, timescale: 600)                  // (inside the first frame, whatever the frame rate)
    try video.insertTimeRange(CMTimeRange(start: source.start, duration: blink), of: track, at: at)
    video.scaleTimeRange(CMTimeRange(start: at, duration: blink), toDuration: hold)
    let rest = source.duration - hold
    if rest > .zero { try video.insertTimeRange(CMTimeRange(start: source.start, duration: rest), of: track, at: at + hold) }
  }

  /// The stretch to reverse for footage a…b of a clip `length` seconds long: the whole clip up to a minute (no trim
  /// ever needs another); otherwise a…b with room each side, half its length but between 2 and 30 seconds.
  public static func stretch(a: Double, b: Double, length: Double) -> (from: Double, to: Double) {
    guard length.isFinite, length > 0 else { return (max(0, a - 2), b + 2) }
    if length <= 60 { return (0, length) }
    let pad = min(30, max(2, (b - a) / 2))
    return (max(0, a - pad), min(length, b + pad))
  }

  /// The copies kept in `dir` (the project's `reversed/` folder), as media entries.
  public static func media(in dir: URL) -> [String: URL] {
    let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
    var out: [String: URL] = [:]
    for f in files where f.pathExtension == "mov" {
      let key = prefix + f.deletingPathExtension().lastPathComponent
      if parse(key) != nil { out[key] = f }
    }
    return out
  }

  /// What `doc`'s reversed pieces need that `media` has no copy for: each clip with the footage to cover.
  public static func missing(_ doc: EditDocument, media: [String: URL]) -> [(clip: String, a: Double, b: Double)] {
    missing(stretches: reversedStretches(doc.pieces, doc.clipOverlays), media: media)
  }
  /// The same for some of an edit's pieces.
  public static func missing(_ pieces: [EditDocument.Piece], media: [String: URL]) -> [(clip: String, a: Double, b: Double)] {
    missing(stretches: reversedStretches(pieces, []), media: media)
  }
  /// The footage each reversed piece and reversed overlay video plays backwards.
  public static func reversedStretches(_ pieces: [EditDocument.Piece], _ overlays: [EditDocument.ClipOverlay]) -> [(clip: String, a: Double, b: Double)] {
    pieces.filter(\.reversed).map { ($0.clip, $0.in, $0.out) } + overlays.filter { $0.valid && $0.reversed }.map { ($0.clip, $0.in, $0.out) }
  }
  static func missing(stretches: [(clip: String, a: Double, b: Double)], media: [String: URL]) -> [(clip: String, a: Double, b: Double)] {
    var out: [(clip: String, a: Double, b: Double)] = []
    for p in stretches where media[p.clip] != nil && MediaKind.of(media[p.clip]!) != .photo {
      guard copy(clip: p.clip, a: p.a, b: p.b, media: media) == nil else { continue }
      // (two pieces of a clip both missing: one copy for both when the stretch for the first covers the second)
      if out.contains(where: { $0.clip == p.clip && $0.a <= p.a && $0.b >= p.b }) { continue }
      out.append((p.clip, p.a, p.b))
    }
    return out
  }

  /// Makes the copies `doc` lacks into `dir`, one after another (`progress` 0…1 over them all), and gives `media` with
  /// them in. Each is written beside its place and moved in, so a copy is never seen half made.
  /// `made`: told each copy it makes (not those it found), so a renderer can delete its own when it's done.
  public static func prepare(_ doc: EditDocument, media: [String: URL], dir: URL,
                             progress: (@Sendable (Double) -> Void)? = nil, made: ((URL) -> Void)? = nil) async throws -> [String: URL] {
    try await prepare(doc.pieces, overlays: doc.clipOverlays, media: media, dir: dir, progress: progress, made: made)
  }
  /// The same for some of an edit's pieces and overlays (those a single frame shows).
  public static func prepare(_ pieces: [EditDocument.Piece], overlays: [EditDocument.ClipOverlay] = [], media: [String: URL], dir: URL,
                             progress: (@Sendable (Double) -> Void)? = nil, made: ((URL) -> Void)? = nil) async throws -> [String: URL] {
    // (copies already made into `dir`, by another renderer of the same edit, count)
    var media = media.merging(Self.media(in: dir)) { a, _ in a }
    let need = missing(stretches: reversedStretches(pieces, overlays), media: media)
    guard !need.isEmpty else { return media }
    for (k, n) in need.enumerated() {
      guard let file = media[n.clip] else { continue }
      if copy(clip: n.clip, a: n.a, b: n.b, media: media) != nil { continue }
      let url = try await make(clip: n.clip, file: file, a: n.a, b: n.b, dir: dir) { p in
        progress?((Double(k) + p) / Double(need.count))
      }
      media[prefix + url.deletingPathExtension().lastPathComponent] = url
      made?(url)
    }
    progress?(1)
    return media
  }

  /// Makes a copy of `clip` (its file `file`) for footage a…b into `dir`: the stretch for it (stretch(a:b:length:)), its
  /// frames reversed. It deletes nothing: other copies go only in a tidy, given what's still needed.
  public static func make(clip: String, file: URL, a: Double, b: Double, dir: URL,
                          progress: (@Sendable (Double) -> Void)? = nil) async throws -> URL {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let asset = AVURLAsset(url: file)
    let length = try await asset.load(.duration).seconds
    let want = stretch(a: a, b: b, length: length)
    let part = dir.appendingPathComponent("making-\(UUID().uuidString).mov")
    defer { try? FileManager.default.removeItem(at: part) }
    let got = try await write(asset, from: want.from, to: want.to, to: part, progress: progress)
    let source = MediaFingerprint.shortID(file)
    // (where the clip has no frames before or after what was asked, the copy still answers for it)
    let url = dir.appendingPathComponent(stem(clip: clip, source: source, from: min(got.from, want.from), to: got.to, reach: max(got.to, want.to)) + ".mov")
    try? FileManager.default.removeItem(at: url)
    try FileManager.default.moveItem(at: part, to: url)
    return url
  }

  /// The media keys of the copies the reversed pieces of `pieces` play from (each one's smallest covering copy in
  /// `media`): what a tidy keeps. A piece with no copy yet needs none of the others.
  public static func needed(_ pieces: [(clip: String, a: Double, b: Double)], media: [String: URL]) -> Set<String> {
    Set(pieces.compactMap { copy(clip: $0.clip, a: $0.a, b: $0.b, media: media)?.key })
  }
  /// The same for the reversed pieces of edits.
  public static func needed(_ docs: [EditDocument], media: [String: URL]) -> Set<String> {
    needed(docs.flatMap { reversedStretches($0.pieces, $0.clipOverlays) }, media: media)
  }

  /// Deletes the copies in `dir` that aren't in `keeping` (media keys, needed(…)): those of clips no longer in the project
  /// (`clips`: clip id to its file now), those made from another file of a clip, and those no edit kept needs. Copies
  /// are told by their names, never by their URLs (the Mac lists /var/… as /private/var/…); half-made ones are left
  /// alone. Call it only when nothing is making or reading a copy that isn't in `keeping`.
  public static func tidy(_ dir: URL, keeping: Set<String>, clips: [String: URL]) {
    let ids = Dictionary(clips.map { (clipID($0.key), MediaFingerprint.shortID($0.value)) }) { a, _ in a }
    for (k, url) in media(in: dir) {
      guard let p = parse(k) else { continue }
      if ids[p.clip] == nil || p.source != ids[p.clip] || !keeping.contains(k) { try? FileManager.default.removeItem(at: url) }
    }
  }

  /// Deletes what copies cut short left in `dir` (the app killed while making one): half-written `making-*.mov` files
  /// not written to for `age` seconds (one being made is written to all the time).
  public static func clearLeftovers(in dir: URL, age: TimeInterval = 600) {
    let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    for f in files where f.lastPathComponent.hasPrefix("making-") && f.pathExtension == "mov" {
      let written = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
      if Date().timeIntervalSince(written) > age { try? FileManager.default.removeItem(at: f) }
    }
  }

  public struct WriteError: LocalizedError {
    public let errorDescription: String?
    init(_ s: String) { errorDescription = s }
  }

  /// Writes the video frames of `asset` from `from` to `to` (source seconds) to `url` last first, each frame where its
  /// mirror falls: the whole frames that overlap the stretch, the original frame [p, p+d) at B − p − d where B is the end
  /// of the last of them. Same size, orientation and colour tags as the source; no sound. Decodes forwards in short runs
  /// from the end and writes each run backwards, so memory stays small whatever the length. Gives the stretch it holds
  /// (A: the first frame's start, B). Cancelling stops it and leaves nothing.
  ///
  /// Every frame's time comes from the same decoded read that gives its picture (p, and d to the next frame's start; the
  /// last frame's to the track's end), never from a read of the compressed samples: with B-frames and an edit list
  /// (x264's and x265's defaults, most phones' HEVC) the two disagree, and a copy timed by the compressed samples came out
  /// a frame off, with its first two frames lost.
  public static func write(_ asset: AVAsset, from: Double, to: Double, to url: URL,
                           progress: (@Sendable (Double) -> Void)? = nil) async throws -> (from: Double, to: Double) {
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw WriteError("no picture to reverse") }
    let (size, transform, formats, nominal, rate, range) = try await track.load(.naturalSize, .preferredTransform, .formatDescriptions, .nominalFrameRate,
                                                                             .estimatedDataRate, .timeRange)
    let format = formats.first
    let fps = Double(max(1, nominal))
    let fallback = CMTime(value: 1, timescale: CMTimeScale(max(1, nominal.rounded())))
    let trackEnd = range.end

    let deep = bitsPerComponent(format) > 8
    let pixel = deep ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    try? FileManager.default.removeItem(at: url)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let w = Int(size.width), h = Int(size.height)
    // plenty: the copy is read again and drawn, never shown as it is (about twice the source's rate, at least 8 bits a pixel a second)
    let bits = max(Double(rate) * 2, Double(w * h) * fps * 0.25)
    var settings: [String: Any] = [AVVideoWidthKey: w, AVVideoHeightKey: h,
                                   AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(bits), AVVideoAllowFrameReorderingKey: false,
                                                                     AVVideoExpectedSourceFrameRateKey: Int(fps.rounded())]]
    if let colour = colourProperties(format) { settings[AVVideoColorPropertiesKey] = colour }
    var input: AVAssetWriterInput?
    for codec in deep ? [AVVideoCodecType.hevc] : [.hevc, .h264] {
      var s = settings
      s[AVVideoCodecKey] = codec
      if codec == .hevc, deep, var c = s[AVVideoCompressionPropertiesKey] as? [String: Any] {
        c[AVVideoProfileLevelKey] = "HEVC_Main10_AutoLevel"
        s[AVVideoCompressionPropertiesKey] = c
      }
      if codec == .h264, var c = s[AVVideoCompressionPropertiesKey] as? [String: Any] {
        c[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel
        s[AVVideoCompressionPropertiesKey] = c
      }
      guard writer.canApply(outputSettings: s, forMediaType: .video) else { continue }
      let i = AVAssetWriterInput(mediaType: .video, outputSettings: s)
      if writer.canAdd(i) { input = i; break }
    }
    guard let input else { throw WriteError("can't write the reversed copy") }
    input.transform = transform
    input.expectsMediaDataInRealTime = false
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? WriteError("can't write the reversed copy") }
    writer.startSession(atSourceTime: .zero)
    var finished = false
    // (off this task: cancelling waits for what the encoder holds, and an encoder that has stopped holds it for ever)
    defer {
      if !finished {
        nonisolated(unsafe) let writer = writer
        DispatchQueue.global(qos: .utility).async { writer.cancelWriting(); try? FileManager.default.removeItem(at: url) }
      }
    }

    // Windows of the source from the end, each read decoded and its frames (those starting inside it: the windows share
    // none) written last first. Each small enough to hold decoded (about 160 MB).
    let bytes = max(1, deep ? w * h * 3 : w * h * 3 / 2)
    let run = min(60, max(4, 160_000_000 / bytes))
    let window = CMTime(seconds: Double(run) / fps, preferredTimescale: 600_000)
    let step = CMTime(seconds: 1 / fps, preferredTimescale: 600_000)
    // (a frame starting within a microsecond of `to` is after the stretch, one ending within one of `from` before it)
    var hi = CMTime(seconds: to - 1e-6, preferredTimescale: 600_000)
    let lowest = CMTimeMaximum(.zero, range.start)
    var next: CMTime?                       // the start of the frame after the last written (it ends the one before)
    var end: CMTime?, first: CMTime?
    var lookAhead = true, done = false, count = 0
    while !done {
      try Task.checkCancellation()
      let lo = hi - window
      // the frames after the stretch, the first time: the first of them ends its last frame
      let ahead = lookAhead ? CMTime(seconds: max(4 / fps, 0.2), preferredTimescale: 600_000) : step
      let decoded = try decode(asset, track: track, pixel: pixel, from: CMTimeMaximum(.zero, lo - step), to: hi + ahead)
      if lookAhead { next = decoded.first { CMTimeCompare($0.time, hi) >= 0 }?.time; lookAhead = false }
      let bottom = CMTimeCompare(lo, lowest) <= 0
      let mine = decoded.filter { CMTimeCompare($0.time, hi) < 0 && (bottom || CMTimeCompare($0.time, lo) >= 0) }
      for f in mine.reversed() {
        try Task.checkCancellation()
        // how long it shows: to the next frame's start; the last frame of the track to the track's end (or a frame's
        // length when that's far off)
        var d = next.map { $0 - f.time } ?? (trackEnd - f.time)
        if next == nil, !(d > .zero && d.seconds <= 4 / fps) { d = fallback }
        guard d > .zero else { continue }                          // (two frames at one time: the first kept)
        if (f.time + d).seconds <= from + 1e-6 { done = true; break }  // before the stretch
        next = f.time
        if end == nil { end = f.time + d }
        var timing = CMSampleTimingInfo(duration: d, presentationTimeStamp: end! - f.time - d, decodeTimeStamp: .invalid)
        var out: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: f.buffer, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                                    sampleBufferOut: &out) == noErr, let out else { throw WriteError("can't retime a frame") }
        try await waitForEncoder({ input.isReadyForMoreMediaData }, failed: { writer.status == .failed ? writer.error ?? WriteError("the reversed copy failed") : nil })
        guard input.append(out) else { throw writer.error ?? WriteError("the reversed copy failed") }
        first = f.time
        count += 1
        if count % 8 == 0, let end { progress?(min(0.99, (end.seconds - f.time.seconds) / max(0.001, end.seconds - from))) }
      }
      // done at the start of the track, at the frame showing at `from`, or after 2 s with no frames before the stretch
      if bottom || first.map({ $0.seconds <= from + 1e-6 }) == true || hi.seconds < from - 2 { done = true }
      hi = lo
    }
    guard let first, let end else { throw WriteError("no frames to reverse") }
    input.markAsFinished()
    // (finished as the frames went in: an encoder that has stopped never finishes, so it's given as long as a frame)
    // (not stopped by a cancel once finishing: the copy is all but made, and a writer cancelled mid-finish isn't
    // something AVFoundation says it handles)
    writer.finishWriting {}
    try await waitForEncoder({ writer.status != .writing }, failed: { nil }, cancellable: false)
    guard writer.status == .completed else { throw writer.error ?? WriteError("the reversed copy failed") }
    finished = true
    progress?(1)
    return (first.seconds, end.seconds)
  }

  /// How long a copy waits for the video encoder to take its next frame (or to finish) before it gives up. An encoder
  /// that has stopped neither fails nor takes frames: the copy waited for ever, "Reversing… 0%" never ended, and each
  /// copy tried again added an encoder more.
  nonisolated(unsafe) static var stallLimit: TimeInterval = 20

  /// Waits until `ready`; throws what `failed` gives, or when `limit` seconds of waiting pass first, or (`cancellable`)
  /// when the task is cancelled. The wait is counted in its own polls, not the clock, so time the app spends suspended
  /// (in the background) doesn't count against the encoder.
  static func waitForEncoder(_ ready: () -> Bool, failed: () -> Error?, limit: TimeInterval = stallLimit, cancellable: Bool = true) async throws {
    let poll = 0.002
    var waited = 0.0
    while !ready() {
      if let e = failed() { throw e }
      if waited > limit { throw WriteError("the video encoder stopped answering") }
      if cancellable { try await Task.sleep(nanoseconds: UInt64(poll * 1e9)) } else { try? await Task.sleep(nanoseconds: UInt64(poll * 1e9)) }
      waited += poll
    }
  }

  /// The decoded frames from `from` to `to`, in order of their times.
  static func decode(_ asset: AVAsset, track: AVAssetTrack, pixel: OSType, from: CMTime, to: CMTime) throws -> [(time: CMTime, buffer: CMSampleBuffer)] {
    let reader = try AVAssetReader(asset: asset)
    let out = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixel,
                                                                     kCVPixelBufferIOSurfacePropertiesKey as String: [:]])
    out.alwaysCopiesSampleData = true
    reader.timeRange = CMTimeRange(start: from, end: to)
    reader.add(out)
    guard reader.startReading() else { throw reader.error ?? WriteError("can't read the clip") }
    defer { reader.cancelReading() }
    var got: [(time: CMTime, buffer: CMSampleBuffer)] = []
    while let sb = out.copyNextSampleBuffer() {
      guard CMSampleBufferGetImageBuffer(sb) != nil else { continue }
      let p = CMSampleBufferGetPresentationTimeStamp(sb)
      if p.isValid { got.append((p, sb)) }
    }
    if reader.status == .failed { throw reader.error ?? WriteError("can't read the clip") }
    return got.sorted { CMTimeCompare($0.time, $1.time) < 0 }
  }

  static func bitsPerComponent(_ f: CMFormatDescription?) -> Int {
    guard let f else { return 8 }
    if let n = CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? NSNumber { return n.intValue }
    let transfer = CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
    return transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
      || transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) ? 10 : 8
  }

  /// The source's colour tags as the writer takes them (all three, or none).
  static func colourProperties(_ f: CMFormatDescription?) -> [String: String]? {
    guard let f,
          let primaries = CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_ColorPrimaries) as? String,
          let transfer = CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String,
          let matrix = CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_YCbCrMatrix) as? String else { return nil }
    return [AVVideoColorPrimariesKey: primaries, AVVideoTransferFunctionKey: transfer, AVVideoYCbCrMatrixKey: matrix]
  }

  /// Where a renderer keeps copies it had to make itself (the app keeps its own in the project).
  public static var cacheDir: URL { FileManager.default.temporaryDirectory.appendingPathComponent("reversed-footage", isDirectory: true) }
}
