// Smaller working copies of camera-sized footage, for the timeline editor's preview alone. Scrubbing ten minutes of an
// iPhone's 4K 60 (HEVC, a keyframe about every second) showed 7 pictures a second on an iPhone 15 Pro even with one seek
// at a time (ExactSeeker): each exact seek decodes from the keyframe before it, up to a second of 4K frames. The copy is
// 1920 on its long side (the preview draws at half the edit's size: 540 × 960 for a 1080 × 1920 edit), the same frame
// rate, the same colour (an HDR clip stays HDR, so the preview tone-maps it as it does the original), a keyframe every
// quarter second and no frames out of order, so a seek decodes a few small frames.
//
// The copy carries only the picture: the preview's sound, Save, the cover, the AI and everything else read the clip's
// own file. Each copy is made once, in the caches (named by the file's path, size and date), one at a time while the
// editor is open; until it's ready the preview plays the original.
import AVFoundation
import CryptoKit
import Foundation
import Observation
import VideoToolbox

/// Observable monitor for local VideoToolbox playback proxies: powers the Mac top-bar `Original | Proxy` pill,
/// `Settings › General & Performance` proxy cache controls, and the Background Operations Activity Popover.
@MainActor @Observable
final class PreviewProxyMonitor {
  static let shared = PreviewProxyMonitor()

  private static let preferKey = "mac.preferPlaybackProxies"
  private static let autoGenerateKey = "mac.autoGeneratePlaybackProxies"

  var preferProxies: Bool = {
    if UserDefaults.standard.object(forKey: PreviewProxyMonitor.preferKey) == nil { return true }
    return UserDefaults.standard.bool(forKey: PreviewProxyMonitor.preferKey)
  }() {
    didSet { UserDefaults.standard.set(preferProxies, forKey: Self.preferKey) }
  }

  var autoGenerateProxies: Bool = {
    if UserDefaults.standard.object(forKey: PreviewProxyMonitor.autoGenerateKey) == nil { return true }
    return UserDefaults.standard.bool(forKey: PreviewProxyMonitor.autoGenerateKey)
  }() {
    didSet { UserDefaults.standard.set(autoGenerateProxies, forKey: Self.autoGenerateKey) }
  }

  private(set) var activeClipName: String? = nil
  private(set) var activeProjectName: String? = nil
  private(set) var completedCount: Int = 0
  private(set) var totalCount: Int = 0
  private(set) var cacheBytes: Int64 = 0
  private(set) var clearingCache = false
  /// Goes up each time the cache is cleared: an open editor stops playing the copies that went (it plays the originals).
  private(set) var cleared = 0

  var isGenerating: Bool { activeClipName != nil }

  func beginClip(project: String, clipName: String, completed: Int, total: Int) {
    activeProjectName = project
    activeClipName = clipName
    completedCount = completed
    totalCount = total
  }

  /// One project's copies are done (or stopped). Another window's, still being made, keep their line.
  func finishBatch(project: String) {
    refreshCacheSize()
    guard activeProjectName == nil || activeProjectName == project else { return }
    activeProjectName = nil
    activeClipName = nil
    completedCount = 0
    totalCount = 0
  }

  func refreshCacheSize() {
    Task.detached(priority: .utility) {
      let bytes = PreviewCopies.cacheSizeBytes()
      await MainActor.run {
        self.cacheBytes = bytes
      }
    }
  }

  func clearCache() {
    guard !clearingCache else { return }
    clearingCache = true
    Task.detached(priority: .utility) {
      PreviewCopies.clearAll()
      let bytes = PreviewCopies.cacheSizeBytes()
      await MainActor.run {
        self.cacheBytes = bytes
        self.clearingCache = false
        self.cleared += 1
      }
    }
  }
}

enum PreviewCopies {
  /// Footage over this many pixels a frame gets a copy: 4K is 8.3 million, 1080p 2.1 million (1080p scrubbed at 34
  /// pictures a second as it is).
  static let over = 2_500_000.0
  /// The copy's long side.
  static let side = 1920.0
  /// A keyframe at least this often, in frames.
  static let keyframes = 15

  /// While the editor's playhead moves or it plays, a copy being made waits between frames: the Mac's video decoder is
  /// the preview's. Read on the copy's own queue, set from the main thread.
  private final class Hold: @unchecked Sendable {
    private let lock = NSLock()
    private var until = 0.0
    func extend(_ to: Double) { lock.lock(); if to > until { until = to }; lock.unlock() }
    var on: Bool { lock.lock(); defer { lock.unlock() }; return ProcessInfo.processInfo.systemUptime < until }
  }
  private static let hold = Hold()
  /// The preview needs the decoder now (a scrub's step, a tick of playing): a copy being made waits until `seconds` after.
  /// Made at the same time as a scrub of 4K footage, the copy halved the pictures the preview showed (on an iPhone 15 Pro,
  /// 7.4 a second to 3.6 over a slow scrub).
  static func holdOff(for seconds: Double = 0.5) { hold.extend(ProcessInfo.processInfo.systemUptime + seconds) }

  private static var folder: URL {
    AppFolders.caches.appendingPathComponent("timeline-preview-copies", isDirectory: true)
  }

  /// Total bytes currently held inside `Caches/timeline-preview-copies` (preview proxies only; never user originals).
  static func cacheSizeBytes() -> Int64 {
    let fm = FileManager.default
    guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
    var total: Int64 = 0
    for f in files {
      if let s = try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize {
        total += Int64(max(0, s))
      }
    }
    return total
  }

  /// Safely removes cached playback proxies in `Caches/timeline-preview-copies` (never touches projects or originals).
  /// A copy still being written (`.part.mov`) is left: it lands whole when it's done, and `cleanUp` takes a stale one.
  static func clearAll() {
    let fm = FileManager.default
    guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
    for f in files where !f.lastPathComponent.hasSuffix(".part.mov") {
      try? fm.removeItem(at: f)
    }
  }

  /// The copy made for `file`, if it's been made (marked as used, so the clean-up keeps it).
  static func made(_ file: URL) -> URL? {
    let url = path(file)
    guard let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return nil }
    if -date.timeIntervalSinceNow > 86_400 { try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path) }
    return url
  }

  /// Copies not used for two weeks (a project deleted, a clip taken out) go, and parts left by a copy stopped a day ago.
  /// They're in the caches, which the system also empties when it needs the room; a copy wanted again is made again.
  static func cleanUp() {
    let fm = FileManager.default
    guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
    for f in files {
      let age = -((try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()).timeIntervalSinceNow
      if age > (f.lastPathComponent.hasSuffix(".part.mov") ? 86_400 : 14 * 86_400) { try? fm.removeItem(at: f) }
    }
  }

  #if DEBUG
  /// The copy made for `file` thrown away (-previewCopyDuringRun: the speed run times the editor while it's made again).
  static func forget(_ file: URL) { try? FileManager.default.removeItem(at: path(file)) }
  #endif

  /// Whether `file` is footage big enough to want a copy. Not footage with see-through parts (HEVC with alpha, ProRes
  /// 4444, PNG or Animation frames): the copy would have none, and its see-through parts would show solid in the preview.
  static func wanted(_ file: URL) async -> Bool {
    guard let v = try? await AVURLAsset(url: file).loadTracks(withMediaType: .video).first,
          let (size, formats) = try? await v.load(.naturalSize, .formatDescriptions) else { return false }
    return Double(abs(size.width * size.height)) > over && !formats.contains(where: seeThrough)
  }

  /// A picture format that may carry see-through parts.
  static func seeThrough(_ f: CMFormatDescription) -> Bool {
    if (CMFormatDescriptionGetExtension(f, extensionKey: kCMFormatDescriptionExtension_ContainsAlphaChannel) as? Bool) == true { return true }
    let png: FourCharCode = 0x706E_6720                  // ('png ')
    return [kCMVideoCodecType_AppleProRes4444, kCMVideoCodecType_AppleProRes4444XQ, kCMVideoCodecType_Animation, png]
      .contains(CMFormatDescriptionGetMediaSubType(f))
  }

  /// Made (or the one already made): written beside its place and moved in only when it's whole, so a copy stopped part
  /// way (the editor closed) leaves nothing that could be read as one.
  static func make(_ file: URL) async throws -> URL {
    if let done = made(file) { return done }
    let url = path(file)
    cleanUp()
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    // (a name of its own: a copy stopped as the editor closed may still be ending as the next one starts)
    let part = url.deletingPathExtension().appendingPathExtension("\(UUID().uuidString).part.mov")
    do { try await write(file, to: part) } catch { try? FileManager.default.removeItem(at: part); throw error }
    // (moved in only where none is yet: another editor window making a copy of the same file may have landed one first,
    // and that one is kept, never written over while it plays)
    do { try FileManager.default.moveItem(at: part, to: url) } catch {
      try? FileManager.default.removeItem(at: part)
      if let landed = made(file) { return landed }
      throw error
    }
    return url
  }

  /// The picture track alone, its frames at their own times, scaled to `side`.
  private static func write(_ file: URL, to out: URL) async throws {
    let asset = AVURLAsset(url: file)
    guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CocoaError(.fileReadCorruptFile) }
    let (size, transform, rate, formats) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate, .formatDescriptions)
    let scale = min(1, side / max(abs(size.width), abs(size.height)))
    let w = Int((abs(size.width) * scale / 2).rounded()) * 2, h = Int((abs(size.height) * scale / 2).rounded()) * 2
    // its colour as filmed: an iPhone's HLG or Dolby Vision (PQ) stays so, in ten bits
    let ext = formats.first.flatMap { CMFormatDescriptionGetExtensions($0) as? [String: Any] }
    let primaries = ext?[kCMFormatDescriptionExtension_ColorPrimaries as String] as? String
    let transfer = ext?[kCMFormatDescriptionExtension_TransferFunction as String] as? String
    let matrix = ext?[kCMFormatDescriptionExtension_YCbCrMatrix as String] as? String
    let hdr = transfer == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String) || transfer == (kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ as String)

    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
      kCVPixelBufferPixelFormatTypeKey as String: hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
    ])
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { throw CocoaError(.fileReadUnknown) }
    reader.add(output)

    let writer = try AVAssetWriter(outputURL: out, fileType: .mov)
    var compression: [String: Any] = [
      AVVideoAverageBitRateKey: 16_000_000,
      AVVideoMaxKeyFrameIntervalKey: keyframes,
      AVVideoAllowFrameReorderingKey: false,
      AVVideoExpectedSourceFrameRateKey: max(1, Int(rate.rounded())),
    ]
    if hdr { compression[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel as String }
    var settings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: w, AVVideoHeightKey: h,
      AVVideoScalingModeKey: AVVideoScalingModeResize, AVVideoCompressionPropertiesKey: compression,
    ]
    // (the three tags together, as the writer takes them: an HDR one missing its primaries or matrix gets BT.2020's, which
    // is what HLG and PQ footage is filmed in, so the preview still sees it as HDR)
    if let transfer, let primaries = primaries ?? (hdr ? AVVideoColorPrimaries_ITU_R_2020 : nil),
       let matrix = matrix ?? (hdr ? AVVideoYCbCrMatrix_ITU_R_2020 : nil) {
      settings[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: primaries, AVVideoTransferFunctionKey: transfer, AVVideoYCbCrMatrixKey: matrix]
    }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    // turned as the original is, its move scaled with it (the preview turns the copy by the original's turn: this is for
    // anything that plays the copy on its own)
    input.transform = CGAffineTransform(a: transform.a, b: transform.b, c: transform.c, d: transform.d, tx: transform.tx * scale, ty: transform.ty * scale)
    input.expectsMediaDataInRealTime = false
    guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
    writer.add(input)
    guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
    guard writer.startWriting() else { reader.cancelReading(); throw writer.error ?? CocoaError(.fileWriteUnknown) }
    writer.startSession(atSourceTime: .zero)

    let copying = Copying(reader: reader, writer: writer, input: input, output: output)
    try await withTaskCancellationHandler {
      try await copying.run()
    } onCancel: {
      copying.stop()
    }
  }

  /// Named by the file (its path inside the app's folder, its size and date) and the copy's make-up. Not by its whole
  /// path: an update of the app moves its folder, and every copy would be made again.
  private static func path(_ file: URL) -> URL {
    let values = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
    let home = NSHomeDirectory(), full = file.standardizedFileURL.path
    let inside = full.hasPrefix(home) ? String(full.dropFirst(home.count)) : full
    let id = "\(inside)|\(values?.fileSize ?? 0)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)|\(Int(side))|\(keyframes)|1"
    let hash = SHA256.hash(data: Data(id.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    return folder.appendingPathComponent(hash + ".mov")
  }

  /// The frames read and written on a queue of their own; finished once, whichever way it ends.
  private final class Copying: @unchecked Sendable {
    let reader: AVAssetReader, writer: AVAssetWriter, input: AVAssetWriterInput, output: AVAssetReaderTrackOutput
    private let queue = DispatchQueue(label: "com.vidagent.preview-copy", qos: .utility)
    private let lock = NSLock()
    private var done: CheckedContinuation<Void, Error>?

    init(reader: AVAssetReader, writer: AVAssetWriter, input: AVAssetWriterInput, output: AVAssetReaderTrackOutput) {
      self.reader = reader; self.writer = writer; self.input = input; self.output = output
    }

    func run() async throws {
      try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
        lock.lock(); done = c; lock.unlock()
        input.requestMediaDataWhenReady(on: queue) { [self] in
          while input.isReadyForMoreMediaData {
            // (the preview first: no frame decoded while the editor's playhead moves or it plays; a read stopped meanwhile
            // ends here as stopped)
            while PreviewCopies.hold.on, reader.status == .reading { usleep(50_000) }
            guard let buffer = output.copyNextSampleBuffer() else {
              // the end of the footage, or a read stopped (cancelled) or failed: only a whole read is a copy
              input.markAsFinished()
              guard reader.status == .completed else {
                writer.cancelWriting()
                finish(reader.status == .cancelled ? CancellationError() : reader.error ?? CocoaError(.fileReadUnknown))
                return
              }
              writer.finishWriting { [self] in finish(writer.status == .completed ? nil : writer.error ?? CocoaError(.fileWriteUnknown)) }
              return
            }
            if !input.append(buffer) {
              reader.cancelReading()
              writer.cancelWriting()
              finish(writer.error ?? CocoaError(.fileWriteUnknown))
              return
            }
          }
        }
      }
    }

    /// The editor closed: the read stops, and the copy ends as cancelled at its next frame.
    func stop() { reader.cancelReading() }

    private func finish(_ error: Error?) {
      lock.lock(); let c = done; done = nil; lock.unlock()
      if let error { c?.resume(throwing: error) } else { c?.resume() }
    }
  }
}
