// The on-device voice: speech made on this Mac, so it works offline and the script never leaves the device. An open voice
// model makes it (Chatterbox Turbo, MIT, Resemble AI, 4-bit; run on the graphics chip by mlx-audio-swift). It shows in
// Text to audio's voice strip as Ivy.
//
// The model (0.4 GB) isn't in the app. It downloads once, when someone first makes speech in Ivy and says yes, from
// Hugging Face (mlx-community/chatterbox-turbo-4bit at a fixed revision, `source` below) into Application
// Support/FreeVoice, kept out of backups: carrying on from where it stopped (FreeVoiceDownload), and each file checked
// against its size and SHA-256. Ivy's tile has a way to remove it again.
//
// A script is made a few sentences at a time (SpeechScript.pieces); before each piece it waits while the app is off
// screen, and a piece that fails because the app left is made again once it's back.
//
// The words: Apple's transcriber (on the device too) listens to the result, and the script's own words take the times of
// what it heard (SpeechScript.timedWords), so the captions keep the script's spelling.
import Foundation
import AVFoundation
import CryptoKit
import Network
import Observation
import os
import UIKit
import VideoAgentCore
#if arch(arm64)
import MLX
import MLXAudioTTS
#endif

@MainActor @Observable
final class FreeVoice {
  static let shared = FreeVoice()

  /// Its id in the voice strip and its name there.
  nonisolated static let voiceID = "free.ivy"
  nonisolated static let name = "Ivy"
  nonisolated static func isFree(_ voice: String?) -> Bool { voice == voiceID }

  /// Ivy saying who she is, bundled, so her tile plays before anything is downloaded.
  nonisolated static var sample: URL? { Bundle.main.url(forResource: "free-voice-sample", withExtension: "m4a") }

  /// UI tests (-uiTestVoices with -uiTestFreeVoice): Ivy shows, her download takes a moment and keeps nothing, and her
  /// speech is the built-in chime, so no test needs the model or a graphics chip.
  nonisolated static var testing: Bool { AudioMaker.testing && ProcessInfo.processInfo.arguments.contains("-uiTestFreeVoice") }

  /// Whether this device shows her: the rule and the devices tested are in VideoAgentCore's FreeVoiceDevices.
  nonisolated static var available: Bool {
    if testing { return true }
    #if arch(arm64)
    let appleSilicon = true
    #else
    let appleSilicon = false
    #endif
    return FreeVoiceDevices.shows(memory: ProcessInfo.processInfo.physicalMemory, appleSilicon: appleSilicon)
  }

  // MARK: the model's files

  struct File: Sendable { let name: String; let bytes: Int; let sha256: String }
  /// mlx-community/chatterbox-turbo-4bit at this commit (MIT, from ResembleAI/chatterbox-turbo).
  nonisolated static let revision = "c63817725071d7b5269c7b558772d6e8cbf59cec"
  nonisolated static let source = URL(string: "https://huggingface.co/mlx-community/chatterbox-turbo-4bit/resolve/\(revision)/")!
  nonisolated static let files: [File] = [
    File(name: "config.json", bytes: 2565, sha256: "8b99a849d4a1bae2576b70f0a4c67bd48faf3f4164b8774d6f12f4cdd2533b7e"),
    File(name: "conds.safetensors", bytes: 164884, sha256: "df9ad2c54848027d94cf01f9fc0ed22bc5d3165df6e6a85c903c1124b8a78a4a"),
    File(name: "added_tokens.json", bytes: 418, sha256: "72e4ab6acb0d9309ac3df4b526ae5fd80a2da5bc5ab7bb02d85096a374f69193"),
    File(name: "merges.txt", bytes: 456318, sha256: "1ce1664773c50f3e0cc8842619a93edc4624525b728b188a9e0be33b7726adc5"),
    File(name: "special_tokens_map.json", bytes: 470, sha256: "92ba8063bf40aa163eadebbfe0de07c2aebe44cf0d4a9e8726580b0781fd2640"),
    File(name: "tokenizer_config.json", bytes: 3878, sha256: "bca16a2ac1ddbd78b8d6228f0031884cc74b6ea54b967d6f6d2ebae9ccde23e6"),
    File(name: "vocab.json", bytes: 999186, sha256: "f6bd25a65e4e63ca31360e9fb11c7e4f9a391a78385d640acd814092dd6eee4f"),
    File(name: "model.safetensors.index.json", bytes: 252012, sha256: "e5ef5ca8e996c3ce3fbca268784942d10150628d20bf8ca8608bac02c87cf3ea"),
    File(name: "model.safetensors", bytes: 414992166, sha256: "59603c7f62272b72d4b1d7870e0bf546b5f88561a367daf6fd6282da997a54a4"),
  ]
  nonisolated static var bytes: Int { files.reduce(0) { $0 + $1.bytes } }
  /// "0.4 GB", as the download's question and the tile's Remove say it.
  nonisolated static var size: String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }

  nonisolated static var folder: URL {
    AppFolders.support
      .appendingPathComponent("FreeVoice/chatterbox-turbo-4bit-\(revision.prefix(7))", isDirectory: true)
  }
  /// Written once every file is in and checked.
  nonisolated private static var readyMark: URL { folder.appendingPathComponent(".ready") }

  // MARK: state

  /// On the device and checked.
  private(set) var downloaded = false
  /// How far the download is (0 to 1) while one runs.
  private(set) var downloading: Double?

  private init() {
    downloaded = !Self.testing && FileManager.default.fileExists(atPath: Self.readyMark.path)
    if Self.testing { onCellular = ProcessInfo.processInfo.arguments.contains("-uiTestCellular"); return }
    network.pathUpdateHandler = { path in
      let cellular = path.status == .satisfied && (path.isExpensive
        || (path.usesInterfaceType(.cellular) && !path.usesInterfaceType(.wifi) && !path.usesInterfaceType(.wiredEthernet)))
      Task { @MainActor in FreeVoice.shared.onCellular = cellular }
    }
    network.start(queue: DispatchQueue(label: "FreeVoice.network"))
  }

  /// Whether the Mac is online through cellular data right now: a phone's Personal Hotspot (which the system marks
  /// expensive), or cellular with no Wi-Fi or wired network, for the download question.
  /// UI tests fake it with -uiTestCellular.
  private(set) var onCellular = false
  private let network = NWPathMonitor()

  nonisolated static func downloadQuestion(cellular: Bool) -> String {
    "\(name) is \(size), downloaded once\(cellular ? ", using cellular data" : ""). After that she's made on this Mac: "
      + "she works offline, and your script stays on your Mac."
  }

  /// Downloads the model (each file checked), reporting how far along it is. Does nothing once it's here.
  func download() async throws {
    if downloaded { return }
    downloading = 0
    defer { downloading = nil }
    if Self.testing {
      for i in 1...10 { try await Task.sleep(for: .milliseconds(120)); downloading = Double(i) / 10 }
      downloaded = true
      return
    }
    let folder = Self.folder
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var keep = URLResourceValues(); keep.isExcludedFromBackup = true
    var parent = folder.deletingLastPathComponent(); try? parent.setResourceValues(keep)
    var done = 0
    for file in Self.files {
      let dest = folder.appendingPathComponent(file.name)
      if await Self.check(dest, file) { done += file.bytes; continue }    // in from an earlier, stopped download
      let before = done
      try await FreeVoiceDownload.fetch(Self.source.appendingPathComponent(file.name), to: dest, bytes: file.bytes) { [weak self] written in
        Task { @MainActor in                            // (not after the download ended: a late one would stay showing)
          if self?.downloading != nil { self?.downloading = Double(before + min(written, file.bytes)) / Double(Self.bytes) }
        }
      }
      guard await Self.check(dest, file) else {
        try? FileManager.default.removeItem(at: dest)
        throw AudioMaker.Failure(errorDescription: "The voice didn't download properly. Try again.")
      }
      done += file.bytes
      downloading = Double(done) / Double(Self.bytes)
    }
    try Data().write(to: Self.readyMark)
    downloaded = true
  }

  /// The file is there, the right size, with the right SHA-256 (worked out off the main thread).
  nonisolated static func check(_ url: URL, _ file: File) async -> Bool {
    guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue, size == file.bytes else { return false }
    return await Task.detached(priority: .utility) {
      guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
      defer { try? handle.close() }
      var hash = SHA256()
      while let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty { hash.update(data: chunk) }
      return hash.finalize().map { String(format: "%02x", $0) }.joined() == file.sha256
    }.value
  }

  /// Removes the downloaded model (Ivy's tile, Remove download). She downloads again the next time she's used.
  func remove() {
    unload()
    try? FileManager.default.removeItem(at: Self.folder.deletingLastPathComponent())
    downloaded = false
  }

  /// Lets go of the model in memory (2 GB while it's loaded): when Text to audio closes, and on a memory warning.
  func unload() {
    #if arch(arm64)
    Task { await Engine.shared.unload() }
    #endif
  }

  // MARK: making speech

  /// The script spoken by Ivy: an m4a file and the script's words, timed. `progress` goes from 0 to 1 as it's made.
  /// Throws CancellationError when the task is cancelled (Text to audio's ×), between pieces.
  func speak(_ script: String, progress: @escaping @Sendable (Double) -> Void) async throws -> (file: URL, words: [Word]) {
    let pieces = SpeechScript.pieces(script)
    guard !pieces.isEmpty else { throw AudioMaker.Failure(errorDescription: "There's nothing to say") }
    if Self.testing {
      for i in 1...4 { try await Task.sleep(for: .milliseconds(400)); progress(Double(i) / 5) }
      guard let chime = SoundLibrary.url("chime") else { throw AudioMaker.Failure(errorDescription: "No test sound") }
      let copy = FileManager.default.temporaryDirectory.appendingPathComponent("free-voice-\(UUID().uuidString).wav")
      try FileManager.default.copyItem(at: chime, to: copy)
      return (copy, TimelineCut.scriptWords(script, length: 0.7))
    }
    guard downloaded else { throw AudioMaker.Failure(errorDescription: "The voice isn't downloaded") }
    #if arch(arm64)
    let made = try await Engine.shared.speak(pieces, from: Self.folder) { done in progress(done * 0.9) }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("free-voice-\(UUID().uuidString).m4a")
    try Self.write(made.samples, rate: made.rate, to: file)
    let heard = (try? await Transcriber.transcribe(file, locale: Transcriber.defaultLocale))?.words ?? []
    progress(1)
    return (file, SpeechScript.timedWords(script, heard: heard, spoken: made.spoken))
    #else
    throw AudioMaker.Failure(errorDescription: "The voice needs Apple silicon")
    #endif
  }

  /// The samples as a mono AAC m4a.
  nonisolated static func write(_ samples: [Float], rate: Int, to url: URL) throws {
    guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1),
          let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else {
      throw AudioMaker.Failure(errorDescription: "Couldn't write the speech")
    }
    buffer.frameLength = AVAudioFrameCount(samples.count)
    samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
    // (a quality, not a bitrate: the encoder refuses some bitrates at 24 kHz mono)
    let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate,
                                                           AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue])
    try file.write(from: buffer)
  }
}

#if arch(arm64)
/// The loaded model, one piece of speech at a time.
private actor Engine {
  static let shared = Engine()
  private var model: ChatterboxModel?
  private var idleUnloadTask: Task<Void, Never>?

  func unload() {
    idleUnloadTask?.cancel()
    idleUnloadTask = nil
    model = nil
    MLX.Memory.clearCache()
  }

  private func scheduleIdleUnload() {
    idleUnloadTask?.cancel()
    idleUnloadTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(60))
      guard !Task.isCancelled else { return }
      await self?.unload()
    }
  }

  private func load(_ folder: URL) async throws -> ChatterboxModel {
    idleUnloadTask?.cancel()
    idleUnloadTask = nil
    if let model { return model }
    // The loader also fetches a second model from Hugging Face (S3TokenizerV2), used only to clone a voice from a
    // recording, which Ivy doesn't do. Pointed at nowhere, that fetch fails at once, so nothing else is downloaded and
    // nothing waits on the network, offline or not (it reads HF_ENDPOINT; Ivy's own files are fetched before this, by
    // FreeVoiceDownload, which doesn't).
    setenv("HF_ENDPOINT", "http://127.0.0.1:9", 1)
    setenv("HF_HUB_CACHE", folder.deletingLastPathComponent().appendingPathComponent("hub").path, 1)
    MLX.Memory.cacheLimit = Self.cacheLimit
    // (MLX's errors while loading come back as a Swift error too, rather than ending the app)
    let loaded = try await withTaskExecutorPreference(MLXThread.shared) {
      try await withError { try await ChatterboxModel.fromModelDirectory(folder, hfToken: nil) }
    }
    model = loaded
    return loaded
  }

  /// Each piece made in turn, with a short pause between (longer at a line break): the samples, the rate, and when each
  /// piece is said. `progress` gets the share of pieces done.
  func speak(_ pieces: [SpeechScript.Piece], from folder: URL, progress: @Sendable (Double) -> Void) async throws
    -> (samples: [Float], rate: Int, spoken: [SpeechScript.Spoken]) {
    let rate: Int
    do { rate = try await load(folder).sampleRate } catch {
      print("FreeVoice: the model didn't load: \(error)")
      unload()
      throw FreeVoicePiece.Failure()
    }
    defer {
      MLX.Memory.clearCache()
      if model != nil { scheduleIdleUnload() }
    }
    var samples: [Float] = [], spoken: [SpeechScript.Spoken] = []
    for (i, piece) in pieces.enumerated() {
      try Task.checkCancellation()
      let made = try await make(piece.text, from: folder, fault: i + 1 == Self.faultPiece)
      let a = Double(samples.count) / Double(rate)
      samples += made
      spoken.append(.init(text: piece.text, a: a, b: Double(samples.count) / Double(rate)))
      if i < pieces.count - 1 { samples += [Float](repeating: 0, count: Int(Double(rate) * (piece.lineEnd ? 0.45 : 0.2))) }
      progress(Double(i + 1) / Double(pieces.count))
    }
    return (samples, rate, spoken)
  }

  /// One piece, made by VideoAgentCore's FreeVoicePiece rules: a try MLX reported an error
  /// in is never read. After the app left mid-piece it's made again with the same
  /// model; after any other MLX error, with the model loaded afresh. A piece that keeps failing ends the making with a
  /// plain sentence.
  private func make(_ text: String, from folder: URL, fault: Bool) async throws -> [Float] {
    var tried = 0
    return try await FreeVoicePiece.make(
      waitOnScreen: {},
      load: { try await self.load(folder) },
      attempt: { model in
        tried += 1
        return try await Self.samples(text, model, fault: fault && tried == 1)
      },
      unload: { await self.unload() },
      again: { error in
        guard error is MLXError else { return nil }
        let away = await MainActor.run { UIApplication.shared.applicationState != .active }
        return away || String(describing: error).contains("background") ? .sameModel : .freshModel
      },
      log: { print($0) })
  }

  /// One try at a piece's samples. Not through the library's sample stream (generateSamplesStream): MLX reports an error
  /// to the error handler on the task (withError's, a task-local the library's own tasks inherit) and goes on; the stream
  /// then read the samples on another task without looking, so a piece whose graphics-chip work had failed read memory
  /// that was never filled in, and the app ended. Here the error is looked at first, and a try that has one is thrown
  /// away unread. The model works in a task of its own, which the first error cancels: the library checks for that
  /// between speech tokens and between its stages, so it stops within a token instead of running on to its 4,096-token
  /// limit and the vocoder over what it made from a failed step.
  private static func samples(_ text: String, _ model: ChatterboxModel, fault: Bool) async throws -> [Float] {
    try await withTaskExecutorPreference(MLXThread.shared) { try await samplesOnTheMLXThread(text, model, fault: fault) }
  }

  private static func samplesOnTheMLXThread(_ text: String, _ model: ChatterboxModel, fault: Bool) async throws -> [Float] {
    let piece = PieceWork()
    return try await withErrorHandler({ message in piece.fail(MLXError.caught(message)) }) {
      let task = Task(executorPreference: MLXThread.shared) { () async throws -> MaterializedArray in   // (inherits the handler, a task-local)
        let audio = try await model.generate(text: text, voice: nil, refAudio: nil, refText: nil, language: nil,
                                             generationParameters: model.defaultGenerationParameters)
        return fault ? Self.failing(audio) : audio
      }
      piece.set(task)
      let made: MaterializedArray? = try await withTaskCancellationHandler {   // (the person's ×: stop the model too)
        do { return try await task.value } catch where piece.error != nil { return nil }
      } onCancel: { task.cancel() }
      if let error = piece.error, !Self.unchecked { throw error }            // never read a try MLX had an error in
      guard let made else { throw CancellationError() }
      return made.asArray(Float.self)
    }
  }

  /// The one thread all of Ivy's MLX work runs on: the model's loading, its making and the reading of its samples. MLX
  /// keeps some of its graphics-chip state per thread (each thread that waits on its work gets its own stream and Metal
  /// command queue, which goes when the thread does), while Swift runs a task on whichever of its threads is free, so the
  /// same piece could touch that state from several threads, some of them gone by the next step. A Mac run under memory
  /// pressure crashed inside MLX's command encoder that way. Run through this executor (a task executor preference), the
  /// library's async code stays on this one thread.
  final class MLXThread: TaskExecutor, @unchecked Sendable {
    static let shared = MLXThread()
    private let jobs = NSCondition()
    private var queue: [UnownedJob] = []

    private init() {
      let thread = Thread { [unowned self] in self.run() }
      thread.name = "FreeVoice.MLX"
      thread.qualityOfService = .userInitiated
      thread.stackSize = 8 << 20                            // (as roomy as the main thread's)
      thread.start()
    }

    func enqueue(_ job: consuming ExecutorJob) {
      let job = UnownedJob(job)
      jobs.lock(); queue.append(job); jobs.signal(); jobs.unlock()
    }

    private func run() {
      while true {
        jobs.lock()
        while queue.isEmpty { jobs.wait() }
        let job = queue.removeFirst()
        jobs.unlock()
        job.runSynchronously(on: asUnownedTaskExecutor())
      }
    }
  }

  /// A piece's model at work: its task, and the first error MLX reported in it, which cancels the task (from whichever
  /// thread MLX reports on).
  private final class PieceWork: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<MaterializedArray, Error>?, first: Error?
    var error: Error? { lock.withLock { first } }
    func set(_ t: Task<MaterializedArray, Error>) { lock.withLock { task = t; if first != nil { t.cancel() } } }
    func fail(_ e: Error) { lock.withLock { if first == nil { first = e }; task?.cancel() } }
  }

  #if DEBUG || FREEVOICE_CHECK
  private static var cacheLimit: Int { FreeVoice.argument("-freeVoiceCacheMB").flatMap { Int($0) }.map { $0 << 20 } ?? 256 << 20 }
  /// -freeVoiceFault <n>: piece n's first try meets an MLX error, as a failed piece of graphics-chip work would.
  private static var faultPiece: Int? { FreeVoice.argument("-freeVoiceFault").flatMap { Int($0) } }
  /// With -freeVoiceFaultUnchecked the samples are read without looking for an error first, as the library's stream does.
  private static var unchecked: Bool { ProcessInfo.processInfo.arguments.contains("-freeVoiceFaultUnchecked") }
  /// The samples plus something MLX can't make (a 64 GB array, larger than any buffer it may have): evaluating it
  /// fails, so the samples are never computed, as when a piece's work on the graphics chip fails.
  private static func failing(_ audio: MaterializedArray) -> MaterializedArray {
    (audio + (MLXArray.zeros([1 << 17, 1 << 17]) + 1).max() * 0).materialized()
  }
  #else
  private static let cacheLimit = 256 << 20
  private static let faultPiece: Int? = nil
  private static let unchecked = false
  private static func failing(_ audio: MaterializedArray) -> MaterializedArray { audio }
  #endif
}
#endif

#if DEBUG || FREEVOICE_CHECK
extension FreeVoice {
  /// The value after a launch argument, e.g. -freeVoiceCacheMB 64.
  nonisolated static func argument(_ name: String) -> String? {
    let a = ProcessInfo.processInfo.arguments
    guard let i = a.firstIndex(of: name), i + 1 < a.count else { return nil }
    return a[i + 1]
  }

}
#endif
