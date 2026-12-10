import Foundation
import CryptoKit

/// Cheap source identity for render caches. Reading file metadata avoids scanning multi-gigabyte originals.
/// An atomic replacement changes its inode/creation time even if a copying tool preserves modification time.
public enum MediaFingerprint {
  public static func key(_ media: [String: URL]) -> String {
    combined(fileKeys(media))
  }

  /// Read each original's metadata once, then select these keys for the frames that use it.
  public static func fileKeys(_ media: [String: URL]) -> [String: String] {
    media.mapValues { fileKey($0) }
  }

  public static func combined(_ keys: [String: String], ids: Set<String>? = nil) -> String {
    let selected = (ids ?? Set(keys.keys)).sorted()
    return digest(selected.flatMap { [$0, keys[$0] ?? "missing"] })
  }

  private static func digest(_ values: [String]) -> String {
    var hash = SHA256()
    func add(_ text: String) {
      let data = Data(text.utf8)
      hash.update(data: Data("\(data.count):".utf8))
      hash.update(data: data)
    }
    values.forEach(add)
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
  }

  /// The file's name, volume and file number, size and dates: not its full path, so the same files keep their key
  /// when their folder moves.
  private static func fileKey(_ url: URL) -> String {
    let file = url.standardizedFileURL.resolvingSymlinksInPath()
    var values = [url.lastPathComponent, file.lastPathComponent]
    guard let a = try? FileManager.default.attributesOfItem(atPath: file.path) else {
      return digest(values + ["missing"])
    }
    for field: FileAttributeKey in [.size, .systemNumber, .systemFileNumber] {
      values.append((a[field] as? NSNumber)?.stringValue ?? "unknown")
    }
    for field: FileAttributeKey in [.modificationDate, .creationDate] {
      // Keep subsecond precision; a user can replace more than one photo within the same second.
      values.append((a[field] as? Date).map { String($0.timeIntervalSince1970.bitPattern) } ?? "unknown")
    }
    return digest(values)
  }

  static func stillFileID(_ path: String) -> String { "file:" + path }

  public static func portableKey(_ media: [String: URL]) -> String {
    digest(media.keys.sorted().flatMap { id -> [String] in
      let file = media[id]!.standardizedFileURL.resolvingSymlinksInPath()
      guard let a = try? FileManager.default.attributesOfItem(atPath: file.path) else { return [id, file.lastPathComponent, "missing"] }
      let size = (a[.size] as? NSNumber)?.stringValue ?? "unknown"
      let time = (a[.modificationDate] as? Date).map { String(Int($0.timeIntervalSince1970.rounded(.down))) } ?? "unknown"
      return [id, file.lastPathComponent, size, time]
    })
  }

  /// A short identity of one file (its fileKey, cut to 12 hex digits): what a file made from it (ReversedFootage) is
  /// named by, so a replaced source is never read through a copy of the old one.
  public static func shortID(_ url: URL) -> String { String(fileKey(url).prefix(12)) }

  /// Sources named by the document, including off-timeline graphic images and extra audio.
  public static func referencedMedia(_ doc: EditDocument, media: [String: URL]) -> [String: URL] {
    var ids = Set(doc.pieces.map(\.clip) + doc.broll.map(\.clip) + doc.audio.tracks.map(\.clip) + doc.clipOverlays.map(\.clip))
    ids.formUnion(doc.freezes.compactMap { $0.still.clip })
    ids.formUnion(doc.clipOverlays.compactMap { $0.frozenStill?.clip })    // (a Freeze's still on the lane: drawn from its clip in an HDR save)
    ids.formUnion(ids.compactMap { doc.clipBackgrounds[$0]?.image })
    ids.formUnion(doc.frames.compactMap(\.image))
    ids.formUnion(doc.pieces.compactMap { $0.ground?.image })       // a piece's Background photo
    ids.formUnion(doc.pieces.compactMap { $0.background?.off == true ? nil : $0.background?.image }) // a piece's Remove BG custom photo
    ids.formUnion(doc.creatorEffects.flatMap(\.images))
    ids.formUnion(graphicsReferences(doc.graphics?.html ?? "", available: Set(media.keys)))
    for refs in motionItemReferences(doc.motion, available: Set(media.keys)).values { ids.formUnion(refs) }
    // the masks made ahead for pieces and overlays cut out (Cutout.swift), and their brush strokes' tracks: a render
    // made before they were is made again once they are
    let cut = Set(doc.pieces.filter { $0.background != nil }.map(\.clip) + doc.clipOverlays.filter { $0.cutout != nil }.map(\.clip))
    ids.formUnion(media.keys.filter { k in cut.contains { k.hasPrefix("cutout:\($0):") || k.hasPrefix("stroke:\($0):") } })
    var files = media.filter { ids.contains($0.key) }
    for freeze in doc.freezes {
      if let path = freeze.still.file { files[stillFileID(path)] = URL(fileURLWithPath: path) }
    }
    return files
  }

  /// Static markup has inspectable frame URLs. Executable HTML can construct any clip URL
  /// without spelling out its scheme or ID, so its dependencies must conservatively include
  /// all available sources. Literal URL matching alone cannot prove such a page is independent.
  public static func graphicsReferences(_ source: String, available: Set<String>) -> Set<String> {
    let source = source.replacingOccurrences(of: "\\/", with: "/")
    // Scripts (including external scripts), event handlers and embedded executable documents
    // can fetch arbitrary project frames. Keep selective reuse only for inspectable markup.
    let executable = #"<\s*script\b|\bon[a-z]+\s*=|javascript\s*:|<\s*(?:iframe|object|embed)\b"#
    if source.range(of: executable, options: [.regularExpression, .caseInsensitive]) != nil { return available }
    let expression = try! NSRegularExpression(pattern: #"va://frame/([^/\s\"'`<>]+)/"#)
    let matches = expression.matches(in: source, range: NSRange(source.startIndex..., in: source))
    var ids = Set<String>()
    for match in matches {
      guard let range = Range(match.range(at: 1), in: source) else { continue }
      let id = String(source[range]).removingPercentEncoding ?? String(source[range])
      if id.contains("${") { return available }
      ids.insert(id)
    }
    // A partial/dynamically assembled URL needs the conservative custom-page fallback.
    if source.components(separatedBy: "va://frame/").count - 1 > matches.count { return available }
    return ids
  }

  /// Motion fields support both {clip,t} and a bare media ID, including nested graphic fields.
  /// Keep each item's dependencies separate so a replaced card does not invalidate other captions/cards.
  public static func motionItemReferences(_ motion: EditDocument.MotionDoc?, available: Set<String>) -> [String: Set<String>] {
    guard let motion, let object = try? JSONSerialization.jsonObject(with: Data(motion.json.utf8)) as? [String: Any],
          let items = object["items"] as? [[String: Any]] else { return [:] }
    func references(_ value: Any) -> Set<String> {
      if let string = value as? String {
        return graphicsReferences(string, available: available).union(available.contains(string) ? [string] : [])
      }
      if let array = value as? [Any] { return array.reduce(into: []) { $0.formUnion(references($1)) } }
      if let dictionary = value as? [String: Any] { return dictionary.values.reduce(into: []) { $0.formUnion(references($1)) } }
      return []
    }
    let library = object["library"] as? [String: Any] ?? [:]
    var result: [String: Set<String>] = [:]
    for item in items {
      guard let id = item["id"] as? String else { continue }
      var refs = references(item["fields"] ?? [:])
      if let fields = item["fields"] as? [String: Any], let template = fields["template"] as? String, let custom = library[template] {
        refs.formUnion(references(custom))
      }
      result[id] = refs
    }
    return result
  }
}
