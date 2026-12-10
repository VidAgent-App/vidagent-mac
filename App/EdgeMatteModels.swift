// On-demand downloader for background removal's edge model (EdgeMatte.mlmodelc, ~68 MB: the edge part of Matting
// Anything 2, Apache License 2.0; built by scripts/convert-edge-matte.py).
//
// The first time background removal is used, the files download from a pinned revision into
// `Application Support/EdgeMatte/<rev7>/` (excluded from backups), resuming across drops via `FreeVoiceDownload.fetch`
// and verifying every file's exact byte size and SHA-256 before writing `.ready`. The object-tracking model
// (`EdgeTAMModels`) downloads alongside it. Until both are ready (offline, tests, a failed download, or the files not
// published yet), `EdgeMatte.isAvailable` stays false and Remove BG cuts out with Apple's cut-out as before.
//
// Installing by hand: put `EdgeMatte.mlmodelc` from scripts/convert-edge-matte.py in
// `~/Library/Application Support/com.vidagent.open/EdgeMatte/<rev7>/` (`<rev7>` the first 7 characters of `revision`),
// with an empty file named `.ready` beside it, and the EdgeTAM models where `EdgeTAMModels` keeps them.
import Foundation
import CryptoKit
import UIKit
import VideoAgentCore

final class EdgeMatteModels: @unchecked Sendable {
  static let shared = EdgeMatteModels()

  struct File: Sendable {
    let path: String
    let bytes: Int
    let sha256: String
  }

  /// The SHA-256 of the file list below (each line "path bytes sha256", sorted), so new files get a new folder.
  static let revision = "ccc53db143b272a2d279042cb8924a174b5df05763b5ef32c372d5001f503a56"
  static let source = URL(string: "https://vidagent.app/smart-matting/\(revision.prefix(7))/")!
  /// Whether the files are published at `source`.
  static let published = true

  static let files: [File] = [
    File(path: "EdgeMatte.mlmodelc/analytics/coremldata.bin", bytes: 243, sha256: "4385599f1f5606cfaa4f0751870419e2cdbfbfbe48bea976229e2a674f1a9cd0"),
    File(path: "EdgeMatte.mlmodelc/coremldata.bin", bytes: 527, sha256: "d2090406b1ad0b1636da841bc770372674d0ad3fa04aa3ae7a83e8ea9b3bee6c"),
    File(path: "EdgeMatte.mlmodelc/metadata.json", bytes: 11679, sha256: "cf1b3dc3d7d5ad2c5a27d0e2f501650baa7a8e8c051c5b35ae1cd514f38ff1ef"),
    File(path: "EdgeMatte.mlmodelc/model.mil", bytes: 1390832, sha256: "54af25bf85c383164e7a372f0058743f89229d3d07dc634fd46681fa6c7d4bb0"),
    File(path: "EdgeMatte.mlmodelc/weights/weight.bin", bytes: 66853760, sha256: "bd9bf6e746e7174449931c2695d21f2fcaa1589887256e0cd65389b601241552"),
  ]

  static let totalBytes = files.reduce(0) { $0 + $1.bytes }

  static var folder: URL {
    AppFolders.support
      .appendingPathComponent("EdgeMatte/\(revision.prefix(7))", isDirectory: true)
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
    EdgeMatte.modelDirectoryProvider = { Self.readyFolder }
    NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { _ in
      EdgeMatte.unload()
    }
  }

  private let lock = NSLock()
  private var activeTask: Task<URL?, Never>?

  var ready: Bool { Self.readyFolder != nil }

  /// Starts fetching the edge model and the tracking model in the background, if they aren't here yet: called when
  /// background removal is used. The cut-out under way doesn't wait for them.
  func prefetch() {
    guard Self.supported, Self.published else { return }
    if !EdgeTAMModels.shared.ready {
      Task.detached(priority: .utility) { _ = await EdgeTAMModels.shared.ensureReady(progress: nil) }
    }
    guard !ready else { return }
    lock.withLock {
      guard activeTask == nil else { return }
      activeTask = Task.detached(priority: .utility) { [weak self] () -> URL? in
        let result = await Self.download()
        self?.lock.withLock { self?.activeTask = nil }
        return result
      }
    }
  }

  private static func download() async -> URL? {
    let dir = folder
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      var keep = URLResourceValues()
      keep.isExcludedFromBackup = true
      var parent = dir.deletingLastPathComponent()
      try? parent.setResourceValues(keep)

      for file in files {
        try Task.checkCancellation()
        let dest = dir.appendingPathComponent(file.path)
        try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        if await verify(dest, file) { continue }
        try await FreeVoiceDownload.fetch(source.appendingPathComponent(file.path), to: dest, bytes: file.bytes) { _ in }
        guard await verify(dest, file) else {
          try? FileManager.default.removeItem(at: dest)
          return nil
        }
      }
      try Data().write(to: readyMark)
      // Remove superseded revision folders after the new revision is verified and ready.
      let keepName = dir.lastPathComponent
      if let siblings = try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil) {
        for item in siblings where item.lastPathComponent != keepName {
          try? FileManager.default.removeItem(at: item)
        }
      }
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
