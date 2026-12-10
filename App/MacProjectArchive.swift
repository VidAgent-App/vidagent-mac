// `.vaproj` project archive export and import, and the starter example project:
// - Export creates a standard ZIP container with `.vaproj` filename using NSFileCoordinator(.forUploading): the edit as
//   it stands (the draft too), the project's media, and footage left in place, copied in so the archive is whole.
//   Renders, cutouts and thumbnails stay behind (they can be made again). A project over the import's limits is
//   refused at export, so an archive that's made can always be opened again.
// - Import extracts `.vaproj` or `.zip` archives purely in-process using Apple's Compression framework (sandbox-safe,
//   no subprocesses), rejecting path traversal, symlinks, zip bombs, and files that aren't a project's own.
// - Example Project synthesizes two short 1080x1920 H.264 sample clips + two texts + a transition locally, so a new
//   project can be explored without importing footage first.
import AVFoundation
import Compression
import CoreGraphics
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import VideoAgentCore
import zlib

/// FileDocument wrapper for exporting `.vaproj` project archives (ZIP container).
struct ProjectArchiveFile: FileDocument {
  /// A zip under its own ending, so the save panel names it `Title.vaproj` and not `Title.vaproj.zip`.
  static let type = UTType(exportedAs: "com.vidagent.project-archive", conformingTo: .zip)
  static var readableContentTypes: [UTType] { [type, .zip] }
  static var writableContentTypes: [UTType] { [type] }
  let url: URL

  init(url: URL) { self.url = url }

  init(configuration: ReadConfiguration) throws {
    throw CocoaError(.fileReadUnsupportedScheme)
  }

  func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
    // (read as it's written out, not into memory first: an archive can be 4 GB; the file stays until the save ends)
    try FileWrapper(url: url, options: [])
  }
}

enum MacProjectArchive {
  struct ArchiveError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
  }

  private static let maxArchiveBytes: UInt64 = 4 * 1024 * 1024 * 1024
  private static let maxTotalUncompressedBytes: UInt64 = 4 * 1024 * 1024 * 1024
  private static let maxSingleFileBytes: UInt64 = 2 * 1024 * 1024 * 1024
  private static let maxEntryCount = 512
  /// The project's own files an archive carries, out and back in. Its folders are made again when they're needed
  /// (thumbnails, proxies) or aren't a project's edit (renders, cutouts).
  private static let rootFiles: Set<String> = [
    "project.json", "edit.json", "draft.json", "timeline-draft.json", "analysis.json",
    "desktop-state.json", "voice-enhance.json", "remade.json",
  ]
  private static let tooLarge = ArchiveError(message:
    "This project is too large for a project archive: the limit is 4 GB in all, 2 GB for one clip and 500 files.")

  /// Builds a temporary `.vaproj` ZIP archive for `sourceDir` (excluding transient caches).
  nonisolated static func createArchive(from sourceDir: URL, title: String) async throws -> URL {
    try await Task.detached(priority: .userInitiated) {
      let fm = FileManager.default
      let tmpRoot = fm.temporaryDirectory.appendingPathComponent("vaproj-export-\(UUID().uuidString)", isDirectory: true)
      let stageFolder = tmpRoot.appendingPathComponent("Project", isDirectory: true)
      try fm.createDirectory(at: stageFolder, withIntermediateDirectories: true)
      var scopedURLs: [URL] = []
      defer { scopedURLs.forEach { $0.stopAccessingSecurityScopedResource() } }
      do {
        // what goes in: the project's own files, its media, and footage left in place under its clip's name
        var sources: [(from: URL, name: String, media: Bool)] = []
        for name in rootFiles.sorted() {
          let src = sourceDir.appendingPathComponent(name)
          if fm.fileExists(atPath: src.path) { sources.append((src, name, false)) }
        }
        let srcMedia = sourceDir.appendingPathComponent("media", isDirectory: true)
        let mediaFiles = ((try? fm.contentsOfDirectory(at: srcMedia, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])) ?? [])
          .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
        for f in mediaFiles { sources.append((f, f.lastPathComponent, true)) }
        let copiedIDs = Set(mediaFiles.map(ClipAnalyzer.shortID))
        var mediaNames = Set(mediaFiles.map { $0.lastPathComponent.lowercased() })
        for entry in LinkedMediaStore.load(from: sourceDir) where !copiedIDs.contains(entry.id) {
          guard let found = LinkedMediaStore.resolve(entry) else {
            throw ArchiveError(message: "\"\(entry.originalName)\" was left where it is and can't be found now. Connect its drive, or take the clip out, then export again.")
          }
          if found.scoped { scopedURLs.append(found.url) }
          let ext = found.url.pathExtension
          let name = ext.isEmpty ? entry.id : "\(entry.id).\(ext)"
          // (two names a Mac's disk reads as one can't sit in one folder)
          guard mediaNames.insert(name.lowercased()).inserted else {
            throw ArchiveError(message: "Two clips would both be named \(name) in the archive. Take one out, then export again.")
          }
          sources.append((found.url, name, true))
        }
        // (nothing the import would turn away: its limits, with room for the archive's own headers)
        var total: UInt64 = 0
        for source in sources {
          let size = UInt64(max(0, (try? source.from.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0))
          guard size <= maxSingleFileBytes else { throw tooLarge }
          total += size
        }
        guard sources.count <= maxEntryCount - 12, total <= maxTotalUncompressedBytes - 64 * 1024 * 1024 else { throw tooLarge }

        let dstMedia = stageFolder.appendingPathComponent("media", isDirectory: true)
        try fm.createDirectory(at: dstMedia, withIntermediateDirectories: true)
        for source in sources {
          try fm.copyItem(at: source.from, to: (source.media ? dstMedia : stageFolder).appendingPathComponent(source.name))
        }
        let safeTitle = title
          .replacingOccurrences(of: "/", with: "-")
          .replacingOccurrences(of: ":", with: "-")
          .trimmingCharacters(in: .whitespacesAndNewlines)
        let dest = tmpRoot.appendingPathComponent((safeTitle.isEmpty ? "VidAgent-Project" : safeTitle) + ".vaproj")
        var coordError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: stageFolder, options: .forUploading, error: &coordError) { zipped in
          do {
            try fm.copyItem(at: zipped, to: dest)
          } catch {
            copyError = error
          }
        }
        try? fm.removeItem(at: stageFolder)
        if let err = coordError ?? copyError { throw err }
        let made = UInt64(max(0, (try? dest.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0))
        guard made > 0, made <= maxArchiveBytes else { throw tooLarge }
        return dest
      } catch {
        try? fm.removeItem(at: tmpRoot)
        throw error
      }
    }.value
  }

  /// Removes the temporary folder holding an exported `.vaproj` archive.
  nonisolated static func cleanupExportedArchive(_ url: URL?) {
    guard let url else { return }
    let folder = url.deletingLastPathComponent()
    if folder.lastPathComponent.hasPrefix("vaproj-export-") {
      try? FileManager.default.removeItem(at: folder)
    }
  }

  /// Safely imports a `.vaproj` or `.zip` project archive into a brand-new local project.
  @MainActor
  static func importArchive(from sourceURL: URL, into library: ProjectLibrary) async throws -> String {
    guard sourceURL.isFileURL else {
      throw ArchiveError(message: "Selected archive could not be read.")
    }
    let newName = ProjectLibrary.newProjectName()

    _ = try await Task.detached(priority: .userInitiated) {
      let scoped = sourceURL.startAccessingSecurityScopedResource()
      defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }
      let vals = try sourceURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
      guard vals.isRegularFile == true else {
        throw ArchiveError(message: "Select a .vaproj or .zip archive file.")
      }
      if let size = vals.fileSize, UInt64(max(0, size)) > maxArchiveBytes {
        throw ArchiveError(message: "Project archive exceeds the 4 GB import limit.")
      }
      let zipData = try Data(contentsOf: sourceURL, options: .mappedIfSafe)
      // (a zip made by hand on a Mac carries a `__MACOSX` folder beside the project's: not part of it)
      let entries = try parseZipEntries(zipData).filter { !$0.path.hasPrefix("__MACOSX/") }
      guard entries.count <= maxEntryCount else {
        throw ArchiveError(message: "Archive has too many files to import safely.")
      }
      guard !entries.isEmpty else {
        throw ArchiveError(message: "Archive contains no readable VidAgent project files.")
      }

      // Strip a shared top-level wrapper folder (e.g. `Project/` or `MyVideo-Backup/`).
      let topPrefixes = Set(entries.compactMap { $0.path.split(separator: "/").first.map(String.init) })
      let stripPrefix: String? = (topPrefixes.count == 1 && entries.allSatisfy { $0.path.contains("/") })
        ? (topPrefixes.first! + "/")
        : nil

      let allowedTopFiles = rootFiles

      return try ProjectLibrary.createProjectDirectory(name: newName) { dir in
        let fm = FileManager.default
        let mediaDir = dir.appendingPathComponent("media", isDirectory: true)
        try fm.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        var totalWritten: UInt64 = 0
        var copiedAny = false

        for entry in entries {
          var rel = entry.path
          if let prefix = stripPrefix, rel.hasPrefix(prefix) {
            rel = String(rel.dropFirst(prefix.count))
          }
          guard !rel.isEmpty, !rel.hasSuffix("/") else { continue }
          let parts = rel.split(separator: "/").map(String.init)
          guard !parts.isEmpty,
                !parts.contains(".."),
                !parts.contains("."),
                !parts.contains("__MACOSX"),
                !parts.contains(where: { $0.hasPrefix(".") }) else {
            continue
          }

          let targetURL: URL
          if parts.count == 1 && allowedTopFiles.contains(parts[0]) {
            targetURL = dir.appendingPathComponent(parts[0])
          } else if parts.count == 2 && parts[0] == "media" && !parts[1].isEmpty {
            targetURL = mediaDir.appendingPathComponent(parts[1])
          } else {
            continue
          }

          guard entry.uncompressedSize <= maxSingleFileBytes,
                totalWritten &+ entry.uncompressedSize <= maxTotalUncompressedBytes else {
            throw ArchiveError(message: "Archive exceeds the maximum extracted size limit.")
          }
          // (two entries with one name, or names a Mac's disk reads as one: the archive isn't ours)
          guard !fm.fileExists(atPath: targetURL.path) else {
            throw ArchiveError(message: "Archive holds two files named \(parts.last ?? rel).")
          }
          let payload = try extractEntry(entry, from: zipData)
          totalWritten += UInt64(payload.count)
          guard totalWritten <= maxTotalUncompressedBytes else {
            throw ArchiveError(message: "Archive exceeds the maximum extracted size limit.")
          }
          try payload.write(to: targetURL, options: .atomic)
          copiedAny = true
        }

        guard copiedAny else {
          throw ArchiveError(message: "Archive did not contain VidAgent project files.")
        }
      }
    }.value

    let store = ProjectStore(name: newName)
    if store.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.title == "Untitled video" {
      let fallback = sourceURL.deletingPathExtension().lastPathComponent
      if !fallback.isEmpty { store.title = fallback }
    }
    store.saveMeta()
    library.refresh()
    return newName
  }

  // MARK: - Hardened Pure-Swift ZIP Reader (Store + Deflate via Apple Compression)

  private struct ZipEntry {
    let path: String
    let compressionMethod: UInt16
    let compressedSize: UInt64
    let uncompressedSize: UInt64
    let localHeaderOffset: UInt64
    let crc: UInt32
  }

  private nonisolated static func readU16(_ data: Data, at offset: Int) -> UInt16 {
    UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
  }

  private nonisolated static func readU32(_ data: Data, at offset: Int) -> UInt32 {
    UInt32(data[offset])
      | (UInt32(data[offset + 1]) << 8)
      | (UInt32(data[offset + 2]) << 16)
      | (UInt32(data[offset + 3]) << 24)
  }

  private nonisolated static func parseZipEntries(_ data: Data) throws -> [ZipEntry] {
    guard data.count >= 22 else {
      throw ArchiveError(message: "File is not a valid .vaproj or .zip archive.")
    }
    let minSearch = max(0, data.count - 65_557)
    var eocdOffset: Int?
    var pos = data.count - 22
    while pos >= minSearch {
      if readU32(data, at: pos) == 0x06054b50 {
        eocdOffset = pos
        break
      }
      pos -= 1
    }
    guard let eocd = eocdOffset else {
      throw ArchiveError(message: "Archive directory header not found.")
    }
    let totalEntries = Int(readU16(data, at: eocd + 10))
    let cdSize = Int(readU32(data, at: eocd + 12))
    let cdOffset = Int(readU32(data, at: eocd + 16))
    // (room for the `__MACOSX` entries a Mac's zip adds beside each file: the project's own are counted once those are out)
    guard totalEntries <= maxEntryCount * 4 else {
      throw ArchiveError(message: "Archive has too many files to import safely.")
    }
    guard cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= data.count else {
      throw ArchiveError(message: "Archive directory bounds are invalid.")
    }

    var cursor = cdOffset
    var out: [ZipEntry] = []
    out.reserveCapacity(totalEntries)
    for _ in 0..<totalEntries {
      guard cursor + 46 <= data.count, readU32(data, at: cursor) == 0x02014b50 else {
        throw ArchiveError(message: "Archive central directory entry is corrupted.")
      }
      let method = readU16(data, at: cursor + 10)
      let crc = readU32(data, at: cursor + 16)
      let compSize32 = readU32(data, at: cursor + 20)
      let uncompSize32 = readU32(data, at: cursor + 24)
      let nameLen = Int(readU16(data, at: cursor + 28))
      let extraLen = Int(readU16(data, at: cursor + 30))
      let commentLen = Int(readU16(data, at: cursor + 32))
      let extAttrs = readU32(data, at: cursor + 38)
      let localOffset32 = readU32(data, at: cursor + 42)
      guard compSize32 != 0xFFFF_FFFF, uncompSize32 != 0xFFFF_FFFF, localOffset32 != 0xFFFF_FFFF else {
        throw ArchiveError(message: "ZIP64 archives larger than 4 GB are not supported.")
      }
      let compSize = UInt64(compSize32)
      let uncompSize = UInt64(uncompSize32)
      let localOffset = UInt64(localOffset32)

      let nameStart = cursor + 46
      let nameEnd = nameStart + nameLen
      let nextCursor = nameEnd + extraLen + commentLen
      guard nextCursor <= data.count else {
        throw ArchiveError(message: "Archive entry extends past end of file.")
      }
      cursor = nextCursor

      // Reject symlinks (UNIX mode S_IFLNK = 0o120000).
      let unixMode = (extAttrs >> 16) & 0o170000
      if unixMode == 0o120000 { continue }

      guard let rawName = String(data: data[nameStart..<nameEnd], encoding: .utf8),
            !rawName.contains("\0"),
            !rawName.contains("\\"),
            !rawName.hasPrefix("/") else {
        continue
      }
      if method != 0 && method != 8 { continue }
      out.append(ZipEntry(
        path: rawName,
        compressionMethod: method,
        compressedSize: compSize,
        uncompressedSize: uncompSize,
        localHeaderOffset: localOffset,
        crc: crc
      ))
    }
    return out
  }

  private nonisolated static func extractEntry(_ entry: ZipEntry, from data: Data) throws -> Data {
    let lh = Int(entry.localHeaderOffset)
    guard lh >= 0, lh + 30 <= data.count, readU32(data, at: lh) == 0x04034b50 else {
      throw ArchiveError(message: "Archive file header is invalid.")
    }
    let nameLen = Int(readU16(data, at: lh + 26))
    let extraLen = Int(readU16(data, at: lh + 28))
    let payloadStart = lh + 30 + nameLen + extraLen
    let payloadEnd = payloadStart + Int(entry.compressedSize)
    guard payloadStart >= 0, payloadEnd <= data.count else {
      throw ArchiveError(message: "Archive payload bounds are invalid.")
    }
    // (a view into the mapped file, not a copy of it: a stored clip can be 2 GB)
    let compressed = data[payloadStart..<payloadEnd]
    guard entry.uncompressedSize <= maxSingleFileBytes else {
      throw ArchiveError(message: "Archive entry exceeds maximum file size.")
    }
    let out: Data
    if entry.compressionMethod == 0 {
      guard entry.compressedSize == entry.uncompressedSize else {
        throw ArchiveError(message: "Archive file header is invalid.")
      }
      out = compressed
    } else {
      let expectedCount = Int(entry.uncompressedSize)
      if expectedCount == 0 { return Data() }
      var dest = Data(count: expectedCount + 1)
      let decodedCount: Int = dest.withUnsafeMutableBytes { dstPtr in
        compressed.withUnsafeBytes { srcPtr in
          guard let dstBase = dstPtr.bindMemory(to: UInt8.self).baseAddress,
                let srcBase = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
          return compression_decode_buffer(
            dstBase,
            expectedCount + 1,
            srcBase,
            compressed.count,
            nil,
            COMPRESSION_ZLIB
          )
        }
      }
      guard decodedCount == expectedCount else {
        throw ArchiveError(message: "Could not safely decompress \(entry.path).")
      }
      dest.count = decodedCount
      out = dest
    }
    guard checksum(out) == entry.crc else {
      throw ArchiveError(message: "\(entry.path) is damaged in this archive.")
    }
    return out
  }

  /// A file's CRC-32, as a zip keeps it (in steps: zlib takes 4 GB at most at a time).
  private nonisolated static func checksum(_ data: Data) -> UInt32 {
    var crc = crc32(0, nil, 0)
    data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
      guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
      var done = 0
      while done < raw.count {
        let step = min(raw.count - done, 1 << 30)
        crc = crc32(crc, base + done, uInt(step))
        done += step
      }
    }
    return UInt32(truncatingIfNeeded: crc)
  }
}

/// Generates a local starter "Example project" so a person can try the timeline, inspector,
/// transitions, captions, scopes, and export without importing external footage first.
enum MacExampleProjectMaker {
  @MainActor
  static func create(in library: ProjectLibrary) async throws -> String {
    let name = ProjectLibrary.newProjectName()

    _ = try await Task.detached(priority: .userInitiated) {
      try ProjectLibrary.createProjectDirectory(name: name) { dir in
        let mediaDir = dir.appendingPathComponent("media", isDirectory: true)
        try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)

        let clipA = mediaDir.appendingPathComponent("Studio Intro.mp4")
        let clipB = mediaDir.appendingPathComponent("Golden Hour B-Roll.mp4")
        try writeSyntheticClip(
          to: clipA,
          duration: 3.2,
          topColor: (0.09, 0.09, 0.12),
          bottomColor: (0.20, 0.16, 0.08),
          accentColor: (0.94, 0.78, 0.36),
          pulsePhase: 0
        )
        try writeSyntheticClip(
          to: clipB,
          duration: 3.2,
          topColor: (0.07, 0.12, 0.18),
          bottomColor: (0.16, 0.10, 0.22),
          accentColor: (0.34, 0.75, 0.79),
          pulsePhase: 1.8
        )

        let edit: [String: Any] = [
          "format": ["width": 1080, "height": 1920, "fps": 30],
          "pieces": [
            ["clip": "Studio Intro", "in": 0.0, "out": 3.0],
            ["clip": "Golden Hour B-Roll", "in": 0.0, "out": 3.0]
          ],
          "transitions": [
            ["at": 3.0, "kind": "fade", "dur": 0.45]
          ],
          // (as the edit keeps a text, EditDocument.TextBlock: its lines, font px, px from the top, and when it shows)
          "texts": [
            ["lines": ["Welcome to VidAgent"], "size": 64, "top": 1400, "from": 0.25, "to": 2.65],
            ["lines": ["Try scrubbing, grading, or AI Edit"], "size": 56, "top": 1400, "from": 3.25, "to": 5.75]
          ]
        ]
        let editData = try JSONSerialization.data(withJSONObject: edit, options: [.sortedKeys])
        // (read back as the renderer reads it: an edit it can't read would open here and never save a video)
        _ = try EditDocument.decode(editData)
        try editData.write(to: dir.appendingPathComponent("edit.json"), options: .atomic)
      }
    }.value

    let store = ProjectStore(name: name)
    store.title = "Example project"
    store.saveMeta()
    library.refresh()
    return name
  }

  private nonisolated static func writeSyntheticClip(
    to url: URL,
    duration: Double,
    topColor: (CGFloat, CGFloat, CGFloat),
    bottomColor: (CGFloat, CGFloat, CGFloat),
    accentColor: (CGFloat, CGFloat, CGFloat),
    pulsePhase: Double
  ) throws {
    let width = 1080
    let height = 1920
    let fps: Int32 = 30
    let frameCount = max(1, Int((duration * Double(fps)).rounded()))

    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let settings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
      AVVideoCompressionPropertiesKey: [
        AVVideoAverageBitRateKey: 6_000_000,
        AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
      ]
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
    input.expectsMediaDataInRealTime = false
    let attrs: [String: Any] = [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: width,
      kCVPixelBufferHeightKey as String: height
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: attrs)
    guard writer.canAdd(input) else {
      throw MacProjectArchive.ArchiveError(message: "Could not initialize example video encoder.")
    }
    writer.add(input)
    guard writer.startWriting() else {
      throw writer.error ?? MacProjectArchive.ArchiveError(message: "Could not start writing example clip.")
    }
    writer.startSession(atSourceTime: .zero)

    let cs = CGColorSpaceCreateDeviceRGB()
    for f in 0..<frameCount {
      while !input.isReadyForMoreMediaData {
        // (a writer that has failed, the disk full, is never ready again)
        guard writer.status == .writing else {
          throw writer.error ?? MacProjectArchive.ArchiveError(message: "Could not write the example clip.")
        }
        Thread.sleep(forTimeInterval: 0.005)
      }
      // (a frame that can't be made stops the clip: one left out would leave it shorter than the edit uses)
      var pb: CVPixelBuffer?
      if let pool = adaptor.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb) }
      guard let pixelBuffer = pb else {
        throw writer.error ?? MacProjectArchive.ArchiveError(message: "Could not write the example clip.")
      }
      CVPixelBufferLockBaseAddress(pixelBuffer, [])
      if let base = CVPixelBufferGetBaseAddress(pixelBuffer),
         let ctx = CGContext(
           data: base,
           width: width,
           height: height,
           bitsPerComponent: 8,
           bytesPerRow: CVPixelBufferGetBytesPerRow(pixelBuffer),
           space: cs,
           bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
         ) {
        let t = Double(f) / Double(fps)
        let w = CGFloat(width), h = CGFloat(height)
        let c1 = CGColor(red: topColor.0, green: topColor.1, blue: topColor.2, alpha: 1)
        let c2 = CGColor(red: bottomColor.0, green: bottomColor.1, blue: bottomColor.2, alpha: 1)
        if let grad = CGGradient(colorsSpace: cs, colors: [c1, c2] as CFArray, locations: [0, 1]) {
          ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: h), end: CGPoint(x: w, y: 0), options: [])
        }
        // Soft moving studio orb + framing grid so scopes, histogram, and color grading respond visibly
        let cx = w * (0.5 + 0.18 * CGFloat(sin(t * 1.4 + pulsePhase)))
        let cy = h * (0.52 + 0.10 * CGFloat(cos(t * 1.1 + pulsePhase)))
        let radius = w * (0.30 + 0.04 * CGFloat(sin(t * 2.2)))
        let glow1 = CGColor(red: accentColor.0, green: accentColor.1, blue: accentColor.2, alpha: 0.55)
        let glow0 = CGColor(red: accentColor.0, green: accentColor.1, blue: accentColor.2, alpha: 0.0)
        if let rad = CGGradient(colorsSpace: cs, colors: [glow1, glow0] as CFArray, locations: [0, 1]) {
          ctx.drawRadialGradient(rad, startCenter: CGPoint(x: cx, y: cy), startRadius: 0, endCenter: CGPoint(x: cx, y: cy), endRadius: radius, options: [])
        }
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.14))
        ctx.setLineWidth(2)
        ctx.stroke(CGRect(x: 54, y: 120, width: w - 108, height: h - 240))
      }
      CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
      let pts = CMTime(value: CMTimeValue(f), timescale: fps)
      guard adaptor.append(pixelBuffer, withPresentationTime: pts) else {
        throw writer.error ?? MacProjectArchive.ArchiveError(message: "Could not write the example clip.")
      }
    }

    input.markAsFinished()
    let sem = DispatchSemaphore(value: 0)
    writer.finishWriting { sem.signal() }
    sem.wait()
    if writer.status == .failed {
      throw writer.error ?? MacProjectArchive.ArchiveError(message: "Failed to finalize example clip.")
    }
  }
}
