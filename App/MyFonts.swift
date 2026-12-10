// Text › Fonts › My fonts: font files of the person's own, picked from Files (.ttf,.otf), kept on this device in
// Application Support/Fonts/mine for every project, and drawn through Graphics.extraFont like a downloaded font. A text
// keeps the font's PostScript name; a device without the file draws that text in the standard font.
import Foundation
import Observation
import VideoAgentCore

@MainActor @Observable
final class MyFonts {
  static let shared = MyFonts()

  struct Font: Identifiable, Equatable, Codable {
    let name: String
    let title: String
    let file: String
    var id: String { name }
  }
  /// In the order they were added, the newest first.
  private(set) var fonts: [Font] = []

  nonisolated static let folder: URL = {
    let dir = AppFolders.support.appendingPathComponent("Fonts/mine", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }()
  nonisolated private static var index: URL { folder.appendingPathComponent("fonts.json") }

  init() {
    fonts = (try? JSONDecoder().decode([Font].self, from: Data(contentsOf: Self.index)))?
      .filter { FileManager.default.fileExists(atPath: Self.folder.appendingPathComponent($0.file).path) } ?? []
  }

  /// The file of one of the person's fonts, by the name a text keeps (Graphics.extraFont asks from any thread).
  nonisolated static func file(_ name: String) -> URL? {
    guard !name.isEmpty, !name.contains("/") else { return nil }
    for ext in ["ttf", "otf"] {
      let url = folder.appendingPathComponent("\(name).\(ext)")
      if FileManager.default.fileExists(atPath: url.path) { return url }
    }
    return nil
  }
  func has(_ name: String) -> Bool { fonts.contains { $0.name == name } }
  /// Which file a font of theirs is now (its size and when it was written), for a render's stamp: nil when it isn't one.
  nonisolated static func stamp(_ name: String) -> String? {
    guard let url = file(name), let a = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
    return "\((a[.size] as? Int) ?? 0)-\(Int(((a[.modificationDate] as? Date) ?? .distantPast).timeIntervalSince1970))"
  }

  enum Problem: LocalizedError {
    case notAFont, unreadable
    var errorDescription: String? {
      switch self {
      case .notAFont: return "That file isn't a font this Mac can use. Pick a .ttf or .otf file."
      case .unreadable: return "That file couldn't be read."
      }
    }
  }

  /// A picked file kept as one of the person's fonts (one already kept is replaced by the new file): what a text keeps.
  @discardableResult
  func add(_ picked: URL) throws -> Font {
    let scoped = picked.startAccessingSecurityScopedResource()
    defer { if scoped { picked.stopAccessingSecurityScopedResource() } }
    let ext = picked.pathExtension.lowercased()
    guard ["ttf", "otf"].contains(ext) else { throw Problem.notAFont }
    guard let data = try? Data(contentsOf: picked) else { throw Problem.unreadable }
    // (read from a copy of our own: the picked file may be gone once its access ends)
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("font-\(UUID().uuidString).\(ext)")
    try data.write(to: temp)
    defer { try? FileManager.default.removeItem(at: temp) }
    guard let names = Graphics.fontFileNames(at: temp), !names.name.contains("/") else { throw Problem.notAFont }
    // what a text keeps: its PostScript name, unless that's a font the app has already (then ours would be drawn in
    // its place in every project using it): "<name>-Mine"
    let name = Self.taken(names.name) ? "\(names.name)-Mine" : names.name
    let file = "\(name).\(ext)", target = Self.folder.appendingPathComponent(file)
    // the new file written beside it first and moved into place, so a render never reads half of one
    let staged = Self.folder.appendingPathComponent(".\(UUID().uuidString).\(ext)")
    try data.write(to: staged, options: .atomic)
    if FileManager.default.fileExists(atPath: target.path) { _ = try FileManager.default.replaceItemAt(target, withItemAt: staged) }
    else { try FileManager.default.moveItem(at: staged, to: target) }
    let other = ext == "ttf" ? "otf" : "ttf"              // (the same font as the other kind of file: the newer one only)
    try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent("\(name).\(other)"))
    let font = Font(name: name, title: picked.deletingPathExtension().lastPathComponent, file: file)
    fonts.removeAll { $0.name == font.name }
    fonts.insert(font, at: 0)
    save()
    return font
  }

  /// These fonts off this device (the files picked stay where they were).
  func remove(_ names: Set<String>) {
    for f in fonts where names.contains(f.name) { try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent(f.file)) }
    fonts.removeAll { names.contains($0.name) }
    save()
  }

  private func save() { try? JSONEncoder().encode(fonts).write(to: Self.index, options: .atomic) }

  /// Whether the app has a font by this name already (bundled, the motion runtime's, or the Google list).
  private static func taken(_ name: String) -> Bool {
    Graphics.textFonts.contains { $0.name == name } || CoverFonts.bundled[name] != nil || RuntimeFonts.table[name] != nil
      || FontDownloads.catalog?.byName[name] != nil
  }

  #if DEBUG
  /// UI tests (-uiTestFontFile <path>): + Add takes this file without Files.
  static var testFile: URL? {
    let args = ProcessInfo.processInfo.arguments
    guard args.contains("-uiPreview"), let at = args.firstIndex(of: "-uiTestFontFile"), at + 1 < args.count else { return nil }
    return URL(fileURLWithPath: args[at + 1])
  }
  #endif
}
