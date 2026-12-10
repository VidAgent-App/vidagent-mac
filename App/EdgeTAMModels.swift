// On-demand downloader and lifecycle manager for the optional on-device smart object tracking Core ML models
// (Meta's EdgeTAM, Apache License 2.0, ~50 MB across four compiled `.mlmodelc` bundles).
//
// Files download once from a pinned immutable commit into `Application Support/EdgeTAM/<rev>/` (excluded from iCloud
// backups), resuming across drops via `FreeVoiceDownload.fetch` and verifying every file's exact byte size and SHA-256
// before writing `.ready`. Whenever the models aren't downloaded yet (offline, UI tests, or download error),
// `EdgeTAMTracker.isAvailable` stays `false` and Custom removal › Smart seamlessly uses the built-in Vision tracker.
import Foundation
import CryptoKit
import Network
import UIKit
import VideoAgentCore

final class EdgeTAMModels: @unchecked Sendable {
  static let shared = EdgeTAMModels()

  struct File: Sendable {
    let path: String
    let bytes: Int
    let sha256: String
  }

  /// Pinned revision of compiled Core ML EdgeTAM bundles (Apache License 2.0, converted from
  /// `facebookresearch/EdgeTAM` @ `7711e01` and `facebook/EdgeTAM` `edgetam.pt`).
  static let revision = "a5bf61c3b94be3b93c948ee0a0e20f73bfba5fac"
  static let source = URL(string: "https://vidagent.app/smart-matting/\(revision.prefix(7))/")!

  static let files: [File] = [
    File(path: "EdgeTAMImageEncoder.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "a97e28b3436b050ec1f735f424b6e0c5936c884702ea55b51f864b347de40ac5"),
    File(path: "EdgeTAMImageEncoder.mlmodelc/coremldata.bin", bytes: 523, sha256: "9e1a16ac6f3d520bce3d6a5088fe2001db0a8ada9ff490e99f33afb141a49e25"),
    File(path: "EdgeTAMImageEncoder.mlmodelc/metadata.json", bytes: 2694, sha256: "bb1ed64c38d0ddb479e297439a80f6db38a4da0c65afa56175cbb9cf94b6bdf4"),
    File(path: "EdgeTAMImageEncoder.mlmodelc/model.mil", bytes: 217758, sha256: "d91d420d2795fe84ee7ea7aac459b3eb0f6c97d8d495fba151b8e1f8865d2aec"),
    File(path: "EdgeTAMImageEncoder.mlmodelc/weights/weight.bin", bytes: 9818368, sha256: "b47c8018a0bee4d029d61261e2a0f5167ddfa4619206fe20f69ae6062b352e74"),
    File(path: "EdgeTAMInitializer.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "1a8147152f33847a868be719f74bca658426d37ea4db2658be4ea395af36dc7d"),
    File(path: "EdgeTAMInitializer.mlmodelc/coremldata.bin", bytes: 721, sha256: "6985484448fffe69e9fdb2580b5a2b3c660ae6a8557fcb38d3a428a8e4c26b88"),
    File(path: "EdgeTAMInitializer.mlmodelc/metadata.json", bytes: 5263, sha256: "ba7cab7435bc1095ec7ee7d114f224fb029113877ca1772a5195527aa1302d11"),
    File(path: "EdgeTAMInitializer.mlmodelc/model.mil", bytes: 129128, sha256: "5956c0f4445988fd78cc34dac08c0f2dfe464e34f4d889d2b2cf5b76a693f92b"),
    File(path: "EdgeTAMInitializer.mlmodelc/weights/weight.bin", bytes: 12983680, sha256: "907279edc06768abd287985b700f04c1b02854461f67f4b28ac2f47479d18338"),
    File(path: "EdgeTAMMemoryEncoder.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "589b8aa7d0a8d1364bc9881d4a61a81bb3459cf93884c5460c9ded6d25ca0483"),
    File(path: "EdgeTAMMemoryEncoder.mlmodelc/coremldata.bin", bytes: 518, sha256: "e59bf39d8f85f93abe207d140d05d687c9fedfede36046094b9adff8e00d121f"),
    File(path: "EdgeTAMMemoryEncoder.mlmodelc/metadata.json", bytes: 2935, sha256: "19ebdde85b4c1ce7e8f0777092d1743e8fb5df0cae7b807b6f4194ec3a30009f"),
    File(path: "EdgeTAMMemoryEncoder.mlmodelc/model.mil", bytes: 105210, sha256: "26982f00f1165e009961de2b1a372b4c07ce322f73a04e3fb1d66defae369e54"),
    File(path: "EdgeTAMMemoryEncoder.mlmodelc/weights/weight.bin", bytes: 3823872, sha256: "6b85de3c655bbaa39102282f9109a7d1cfcc696d3faa99451aea604d888a3976"),
    File(path: "EdgeTAMPropagator.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "126121c4d297fd45cac95849d11e1e600d98a06c3e3085ff89084b7461ed99b5"),
    File(path: "EdgeTAMPropagator.mlmodelc/coremldata.bin", bytes: 719, sha256: "b164c14e06ccb61372e9328858a0c8446ef06208d389b4be2efefd99cd1fb32e"),
    File(path: "EdgeTAMPropagator.mlmodelc/metadata.json", bytes: 5359, sha256: "6878c389bd0cb41949335fd698772c6106321e324c7173de4eaa5071b39ee7c2"),
    File(path: "EdgeTAMPropagator.mlmodelc/model.mil", bytes: 176642, sha256: "b3801996342a9e81f7a4e8403a6a0810510d2c58d9c22f5616512a644a7e8ed0"),
    File(path: "EdgeTAMPropagator.mlmodelc/weights/weight.bin", bytes: 24848384, sha256: "85ef7919e6bb14624bdfa2c8fd8d38e3a92bacddeadb85feae3a8993182e3873"),
  ]

  static let totalBytes = files.reduce(0) { $0 + $1.bytes }

  static var folder: URL {
    AppFolders.support
      .appendingPathComponent("EdgeTAM/\(revision.prefix(7))", isDirectory: true)
  }

  private static var readyMark: URL { folder.appendingPathComponent(".ready") }

  /// Disabled during automated UI/unit tests so test runs never touch the network.
  static var supported: Bool {
    let args = ProcessInfo.processInfo.arguments
    if args.contains(where: { $0.hasPrefix("-uiTest") }) { return false }
    if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return false }
    return true
  }

  /// Verified model directory when ready on disk, or `nil` otherwise.
  static var readyFolder: URL? {
    guard supported, FileManager.default.fileExists(atPath: readyMark.path) else { return nil }
    return folder
  }

  /// Registers the model directory provider with `VideoAgentCore` and hooks memory-warning cleanup at app startup.
  static func configure() {
    EdgeTAMTracker.modelDirectoryProvider = { Self.readyFolder }
    NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
      EdgeTAMTracker.unload()
    }
  }

  private let lock = NSLock()
  private var activeTask: Task<URL?, Never>?
  private var listeners: [UUID: @Sendable (Double) -> Void] = [:]
  private var lastProgress = 0.0
  private var onExpensiveNetwork = false
  private let pathMonitor = NWPathMonitor()

  private init() {
    if Self.supported {
      pathMonitor.pathUpdateHandler = { [weak self] path in
        let expensive = path.status == .satisfied && (path.isExpensive
          || (path.usesInterfaceType(.cellular) && !path.usesInterfaceType(.wifi) && !path.usesInterfaceType(.wiredEthernet)))
        self?.lock.withLock { self?.onExpensiveNetwork = expensive }
      }
      pathMonitor.start(queue: DispatchQueue(label: "EdgeTAMModels.network"))
    }
  }

  var ready: Bool { Self.readyFolder != nil }

  /// Starts a quiet background download when the user opens Custom removal on Wi-Fi / wired Ethernet so the very first
  /// Smart selection snaps with EdgeTAM without waiting. On cellular, defers until the user actually runs Smart apply.
  func warmUpIfOnWiFi() {
    guard Self.supported, !ready else { return }
    let expensive = lock.withLock { onExpensiveNetwork }
    guard !expensive else { return }
    Task.detached(priority: .utility) { _ = await self.ensureReady(progress: nil) }
  }

  /// Ensures all four Core ML model bundles are downloaded and SHA-256 verified, joining any already-running download.
  /// Returns the verified folder on success, or `nil` when unsupported, offline, cancelled, or verification fails
  /// (callers fall back smoothly to Apple Vision tracking).
  func ensureReady(progress: (@Sendable (Double) -> Void)?) async -> URL? {
    if let existing = Self.readyFolder {
      progress?(1)
      return existing
    }
    guard Self.supported else { return nil }

    let listenerID = UUID()
    let task: Task<URL?, Never> = lock.withLock {
      if let progress {
        listeners[listenerID] = progress
        if lastProgress > 0 { progress(lastProgress) }
      }
      if let running = activeTask { return running }
      lastProgress = 0
      let started = Task.detached(priority: .userInitiated) { [weak self] () -> URL? in
        guard let self else { return nil }
        let result = await self.performDownload()
        self.lock.withLock {
          self.activeTask = nil
          self.listeners.removeAll()
          self.lastProgress = result != nil ? 1 : 0
        }
        return result
      }
      activeTask = started
      return started
    }

    defer {
      lock.withLock { _ = listeners.removeValue(forKey: listenerID) }
    }
    return await task.value
  }

  private func broadcast(_ value: Double) {
    let clamped = min(max(value, 0), 1)
    let callbacks: [@Sendable (Double) -> Void] = lock.withLock {
      lastProgress = clamped
      return Array(listeners.values)
    }
    for cb in callbacks { cb(clamped) }
  }

  private func performDownload() async -> URL? {
    let dir = Self.folder
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      var keep = URLResourceValues()
      keep.isExcludedFromBackup = true
      var parent = dir.deletingLastPathComponent()
      try? parent.setResourceValues(keep)

      var done = 0
      for file in Self.files {
        try Task.checkCancellation()
        let dest = dir.appendingPathComponent(file.path)
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        if await Self.verify(dest, file) {
          done += file.bytes
          broadcast(Double(done) / Double(Self.totalBytes))
          continue
        }
        let before = done
        let url = Self.source.appendingPathComponent(file.path)
        try await FreeVoiceDownload.fetch(url, to: dest, bytes: file.bytes) { [weak self] written in
          self?.broadcast(Double(before + min(written, file.bytes)) / Double(Self.totalBytes))
        }
        guard await Self.verify(dest, file) else {
          try? FileManager.default.removeItem(at: dest)
          return nil
        }
        done += file.bytes
        broadcast(Double(done) / Double(Self.totalBytes))
      }
      try Data().write(to: Self.readyMark)
      broadcast(1)
      return dir
    } catch {
      return nil
    }
  }

  private static func verify(_ url: URL, _ file: File) async -> Bool {
    guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue,
          size == file.bytes else { return false }
    return await Task.detached(priority: .utility) {
      guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
      defer { try? handle.close() }
      var hash = SHA256()
      while let chunk = try? handle.read(upToCount: 4 << 20), !chunk.isEmpty { hash.update(data: chunk) }
      return hash.finalize().map { String(format: "%02x", $0) }.joined() == file.sha256
    }.value
  }
}
