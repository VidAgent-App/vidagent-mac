// The Google Fonts the app downloads in the background: every family in the google-fonts.json catalogue in the app
// bundle, as WOFF2 files named by their SHA-256 in Application Support/Fonts/google. Like AnalysisRunner it runs in a
// plain Task; whatever is still missing is picked up at the next launch. VAScheme serves the files and
// each family's faces to the motion runtime (va://font/google/…), and fetches a single file on demand when a video needs
// one before the download reaches it.
import Foundation
import CryptoKit
import Observation
import VideoAgentCore

@MainActor @Observable
final class FontDownloads {
  static let shared = FontDownloads()
  static let taskID = "com.vidagent.open.fonts"

  enum State: Equatable { case idle, downloading, done, failed(Int) }
  private(set) var state: State = .idle
  private(set) var bytesDone: Int64 = 0
  private(set) var filesDone = 0
  /// Families with every file on the device, in the order they finished (the screen's specimens).
  private(set) var finished: [String] = []
  var bytesTotal: Int64 { Int64(Self.catalog?.bytes ?? 0) }
  var familyCount: Int { Self.catalog?.families.count ?? 0 }
  var fraction: Double { bytesTotal > 0 ? min(1, Double(bytesDone) / Double(bytesTotal)) : 1 }

  private var runID = UUID()

  // MARK: the catalog and where its files live

  struct Catalog: Sendable {
    struct File: Sendable { let sha: String; let bytes: Int; let range: Int }
    struct Face: Sendable { let weight: Int; let italic: Bool; let files: [File] }
    struct Family: Sendable { let id: String; let name: String; let category: String; let faces: [Face] }
    let cdn: URL, assets: String, ranges: [String], families: [Family], bytes: Int
    let byID: [String: Family]
    let byName: [String: Family]
    /// The range of the Latin letters (a file with no range covers every letter it has).
    let latin: Int?
    /// Every file once (variable fonts share one file across weights), with the family it completes.
    let files: [(sha: String, bytes: Int)]

    init?(_ data: Data) {
      guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let cdn = (o["cdn"] as? String).flatMap(URL.init(string:)), let assets = o["assets"] as? String,
            let ranges = o["ranges"] as? [String], let rows = o["families"] as? [[Any]] else { return nil }
      var families: [Family] = [], seen = Set<String>(), files: [(sha: String, bytes: Int)] = []
      for row in rows {
        guard row.count >= 6, let id = row[0] as? String, let name = row[1] as? String, let faces = row[5] as? [[Any]] else { continue }
        let parsed = faces.compactMap { f -> Face? in
          guard f.count >= 3, let w = f[0] as? Int, let it = f[1] as? Int, let fs = f[2] as? [[Any]] else { return nil }
          return Face(weight: w, italic: it == 1, files: fs.compactMap { x in
            guard x.count >= 3, let sha = x[0] as? String, let b = x[1] as? Int, let r = x[2] as? Int,
                  sha.count == 64, sha.allSatisfy(\.isHexDigit) else { return nil }
            return File(sha: sha, bytes: b, range: r)
          })
        }
        for f in parsed.flatMap(\.files) where seen.insert(f.sha).inserted { files.append((sha: f.sha, bytes: f.bytes)) }
        families.append(Family(id: id, name: name, category: row[2] as? String ?? "", faces: parsed))
      }
      self.cdn = cdn; self.assets = assets; self.ranges = ranges; self.families = families
      self.files = files; self.bytes = files.reduce(0) { $0 + $1.bytes }
      self.byID = Dictionary(families.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
      self.byName = Dictionary(families.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
      self.latin = ranges.firstIndex { $0.hasPrefix("U+0000-00FF") }
    }

    /// The face a timeline text uses: upright if it has one (some script families are only italic), as near bold
    /// as it has (the bundled text fonts are bold too).
    func textFace(_ name: String) -> Face? {
      guard let faces = byName[name]?.faces else { return nil }
      let upright = faces.filter { !$0.italic }
      return (upright.isEmpty ? faces : upright).min { abs($0.weight - 700) < abs($1.weight - 700) }
    }

    /// That face's files, the Latin one (or one with no range) first, then the other scripts.
    func textFiles(_ name: String) -> [File] {
      (textFace(name)?.files ?? []).sorted { a, b in
        func first(_ f: File) -> Bool { f.range == latin || !ranges.indices.contains(f.range) || ranges[f.range].isEmpty }
        return first(a) && !first(b)
      }
    }

    func url(_ sha: String) -> URL { cdn.appendingPathComponent(assets).appendingPathComponent("\(sha).woff2") }

    /// A family's @font-face rules, for a page that links them.
    func css(_ id: String) -> Data? {
      guard let fam = byID[id] else { return nil }
      let name = fam.name.replacingOccurrences(of: "\"", with: "")
      let rules = fam.faces.flatMap { face in face.files.map { f in
        let range = ranges.indices.contains(f.range) && !ranges[f.range].isEmpty ? " unicode-range: \(ranges[f.range]);" : ""
        return "@font-face { font-family: \"\(name)\"; src: url(\"va://font/google/\(f.sha).woff2\") format(\"woff2\"); font-weight: \(face.weight); font-style: \(face.italic ? "italic" : "normal");\(range) }"
      } }
      return Data(rules.joined(separator: "\n").utf8)
    }

    /// A family's faces in the shard format ({p: {a, f}}), for the motion runtime.
    func shard(_ id: String) -> Data? {
      guard let fam = byID[id] else { return nil }
      var assets: [[Any]] = [], index: [String: Int] = [:]
      let faces: [[Any]] = fam.faces.map { face in
        [face.weight, face.italic ? 1 : 0, face.files.map { f -> [Any] in
          let i = index[f.sha] ?? { assets.append([f.sha, f.bytes, "w"]); index[f.sha] = assets.count - 1; return assets.count - 1 }()
          return [i, ranges.indices.contains(f.range) ? ranges[f.range] : ""]
        }]
      }
      return try? JSONSerialization.data(withJSONObject: ["p": ["i": fam.id, "n": fam.name, "a": assets, "f": faces]])
    }
  }

  nonisolated static let catalog: Catalog? = Bundle.main.url(forResource: "google-fonts", withExtension: "json")
    .flatMap { try? Data(contentsOf: $0) }.flatMap(Catalog.init)

  nonisolated static let folder: URL = {
    var dir = AppFolders.support.appendingPathComponent("Fonts/google")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var flags = URLResourceValues(); flags.isExcludedFromBackup = true   // downloadable again: not worth backup space
    try? dir.setResourceValues(flags)
    return dir
  }()

  nonisolated static func file(_ sha: String) -> URL { folder.appendingPathComponent("\(sha).woff2") }

  // MARK: text's fonts

  /// The timeline's Text › Font offers these too: the render draws a family once its face's Latin file is here
  /// (Graphics.extraFont), with whatever other scripts' files are here as well.
  nonisolated static func installTextFonts() {
    // (which file one of the person's own is, so a saved video's chunks and the preview draw a replaced one anew)
    Graphics.ownFontStamp = { MyFonts.stamp($0) }
    Graphics.extraFont = { name in
      // the person's own fonts (Text › Fonts › My fonts), kept on this device
      if let mine = MyFonts.file(name) { return ([mine], nil) }
      // the motion runtime's faces the app carries (the cover's Trending fonts): always here, nothing to download
      if let bundled = CoverFonts.bundled[name], let url = Bundle.main.url(forResource: (bundled.file as NSString).deletingPathExtension,
                                                                           withExtension: (bundled.file as NSString).pathExtension) {
        return ([url], bundled.weight)
      }
      guard let catalog, let face = catalog.textFace(name) else { return nil }
      let files = catalog.textFiles(name).filter { has($0.sha) }.map { file($0.sha) }
      guard let first = catalog.textFiles(name).first, has(first.sha) else { return nil }
      return (files, Double(face.weight))
    }
  }

  /// Whether a text can be drawn in this family here now (its Latin file).
  nonisolated static func hasText(_ name: String) -> Bool { MyFonts.file(name) != nil || CoverFonts.bundled[name] != nil || catalog?.textFiles(name).first.map { has($0.sha) } ?? false }
  /// Whether every script's file of the family is here (an interrupted download can leave the Latin one alone).
  nonisolated static func textComplete(_ name: String) -> Bool { MyFonts.file(name) != nil || CoverFonts.bundled[name] != nil || catalog?.textFiles(name).allSatisfy { has($0.sha) } ?? false }

  /// Fetches a family's text face (every script's file), the Latin one first; true once it can be drawn.
  nonisolated static func fetchText(_ name: String) async -> Bool {
    if CoverFonts.bundled[name] != nil || MyFonts.file(name) != nil { return true }   // the app carries it, or it's theirs
    guard let catalog else { return false }
    let files = catalog.textFiles(name)
    guard let first = files.first, await fetch(first.sha) != nil else { return false }
    for f in files.dropFirst() { _ = await fetch(f.sha) }
    return true
  }
  nonisolated static func has(_ sha: String) -> Bool { FileManager.default.fileExists(atPath: file(sha).path) }

  /// One file from the mirror, checked against its SHA-256 before it's kept (a partial or wrong file never counts).
  nonisolated static func fetch(_ sha: String) async -> URL? {
    guard let catalog, sha.count == 64, sha.allSatisfy(\.isHexDigit) else { return nil }
    if has(sha) { return file(sha) }
    for attempt in 0..<3 {
      if attempt > 0 { try? await Task.sleep(for: .seconds(Double(attempt))) }
      guard let (data, resp) = try? await URLSession.shared.data(from: catalog.url(sha)),
            (resp as? HTTPURLResponse)?.statusCode == 200 else { continue }
      guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha else { continue }
      do { try data.write(to: file(sha), options: .atomic); return file(sha) } catch { return nil }
    }
    return nil
  }

  // MARK: the download

  init() { recount() }

  /// What's on the device already (a launch after an earlier, interrupted download).
  private func recount() {
    guard let catalog = Self.catalog else { state = .done; return }
    var bytes: Int64 = 0, n = 0
    for f in catalog.files where Self.has(f.sha) { bytes += Int64(f.bytes); n += 1 }
    bytesDone = bytes; filesDone = n
    if n == catalog.files.count { state = .done }
  }

  /// Starts (or resumes) the download; does nothing while one runs or once everything is here.
  func start() {
    guard state != .downloading else { return }
    recount()
    guard state != .done else { return }
    state = .downloading
    runID = UUID()
    let id = runID
    Task { await run(id: id) }
  }

  private var running = false

  private func run(id: UUID) async {
    guard runID == id, !running, state == .downloading, let catalog = Self.catalog else { return }
    running = true
    defer { running = false }
    // families still waiting on a file, so each can be listed the moment it's complete
    var waiting: [String: (name: String, left: Set<String>)] = [:]
    for fam in catalog.families {
      let left = Set(fam.faces.flatMap(\.files).map(\.sha).filter { !Self.has($0) })
      if !left.isEmpty { waiting[fam.id] = (fam.name, left) }
    }
    let byFile = Dictionary(grouping: waiting.flatMap { id, v in v.left.map { ($0, id) } }, by: \.0).mapValues { $0.map(\.1) }
    let missing = catalog.files.filter { !Self.has($0.sha) }
    var failed = 0, next = 0
    await withTaskGroup(of: (String, Int, Bool).self) { group in
      // 8 at a time: each finished file starts the next one, until the list ends
      while next < min(8, missing.count) {
        let f = missing[next]; next += 1
        group.addTask { (f.sha, f.bytes, await Self.fetch(f.sha) != nil) }
      }
      for await (sha, bytes, ok) in group {
        if ok {
          bytesDone += Int64(bytes); filesDone += 1
          for fid in byFile[sha] ?? [] {
            waiting[fid]?.left.remove(sha)
            if let w = waiting[fid], w.left.isEmpty { finished.append(w.name); waiting[fid] = nil }
          }
        } else { failed += 1 }
        if next < missing.count {
          let f = missing[next]; next += 1
          group.addTask { (f.sha, f.bytes, await Self.fetch(f.sha) != nil) }
        }
      }
    }
    guard runID == id else { return }
    state = failed > 0 ? .failed(failed) : .done
  }
}
