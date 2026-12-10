// The looks someone imports (.cube files) for the timeline editor's Filters › Mine, kept in the app's own folder on this
// device. Every look is registered with Looks, so the preview and every render here draw it. A video names its look, so
// after a rename the look still answers to its old names (`was`).
import Foundation
import VideoAgentCore

@MainActor @Observable
final class MyLooks {
  struct Failure: LocalizedError { var errorDescription: String? }
  struct Look: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    /// The names it had before (a video made before a rename still finds it).
    var was: [String] = []
    /// Its .cube file in the folder.
    var file: String
  }

  static let shared = MyLooks()
  static let mostBytes = 10 * 1024 * 1024

  /// The looks on this device.
  private(set) var looks: [Look] = []
  /// Goes up whenever the registered looks change (one was added, renamed or removed): the preview draws again.
  private(set) var revision = 0

  /// Their names, A to Z.
  var names: [String] { looks.map(\.name).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
  /// The look a video's filter name means now: its own name, or the name it has since a rename. Nil for anything else.
  func current(_ name: String?) -> String? {
    guard let name else { return nil }
    return (looks.first { $0.name == name } ?? looks.first { $0.was.contains(name) })?.name
  }

  // MARK: Launch

  /// Registers the looks on this device (at launch).
  static func load() { shared.start() }

  private func start() {
    #if DEBUG
    Self.prepareTesting()
    #endif
    if let data = UserDefaults.standard.data(forKey: Self.indexKey), let saved = try? JSONDecoder().decode([Look].self, from: data) {
      looks = saved
    }
    registerAll()
  }

  // MARK: Import, rename, remove

  /// A .cube file picked in Files: kept on this device and registered under its title (or its file name), made unique.
  /// Its name.
  func add(_ url: URL) throws -> String {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let data = try Data(contentsOf: url)
    guard data.count <= Self.mostBytes else { throw Failure(errorDescription: "That look is too big: 10 MB at most.") }
    guard let text = String(data: data, encoding: .utf8) else { throw Failure(errorDescription: "That isn't a .cube look.") }
    let cube = try CubeLUT(text: text)
    let base = (cube.title?.isEmpty == false ? cube.title! : url.deletingPathExtension().lastPathComponent)
      .replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces)
    var name = base.isEmpty ? "My look" : base, n = 2
    while taken(name) { name = "\(base.isEmpty ? "My look" : base) \(n)"; n += 1 }
    let file = UUID().uuidString + ".cube"
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try data.write(to: folder.appendingPathComponent(file), options: .atomic)
    parsed[file] = cube
    looks.append(Look(id: UUID().uuidString, name: name, file: file))
    save()
    registerAll()
    return name
  }

  /// A name in use here: a filter's, a look's, or a look's old name (a video on this device may still use it).
  private func taken(_ name: String, except id: String? = nil) -> Bool {
    Filters.named(name) != nil || looks.contains { $0.id != id && ($0.name.caseInsensitiveCompare(name) == .orderedSame || $0.was.contains(name)) }
  }

  func rename(_ name: String, to newName: String) throws {
    let n = newName.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
    guard let i = looks.firstIndex(where: { $0.name == name }), n != name else { return }
    guard !n.isEmpty else { throw Failure(errorDescription: "Give the look a name.") }
    guard !taken(n, except: looks[i].id) else { throw Failure(errorDescription: "You already have a filter or look called “\(n)”.") }
    looks[i].was = Array((looks[i].was.filter { $0 != name && $0 != n } + [name]).suffix(10))
    looks[i].name = n
    save()
    registerAll()
  }

  func remove(_ name: String) {
    guard let look = looks.first(where: { $0.name == name }) else { return }
    try? FileManager.default.removeItem(at: folder.appendingPathComponent(look.file))
    parsed[look.file] = nil
    looks.removeAll { $0.id == look.id }
    save()
    registerAll()
  }

  // MARK: The registered looks

  @ObservationIgnored private var parsed: [String: CubeLUT] = [:]
  @ObservationIgnored private var registered: Set<String> = []

  /// Every look registered under its name and its old names (a look's name now wins over another's old one).
  private func registerAll() {
    var map: [String: CubeLUT] = [:]
    func cube(_ l: Look) -> CubeLUT? {
      if let c = parsed[l.file] { return c }
      let c = try? CubeLUT(contentsOf: folder.appendingPathComponent(l.file))
      parsed[l.file] = c
      return c
    }
    for l in looks { if let c = cube(l) { for w in l.was { map[w] = c } } }
    for l in looks { if let c = cube(l) { map[l.name] = c } }
    for gone in registered where map[gone] == nil { Looks.remove(gone) }
    for (name, c) in map { Looks.register(name, c) }
    registered = Set(map.keys)
    revision += 1
  }

  // MARK: Storage

  private var folder: URL {
    let base = AppFolders.support
    #if DEBUG
    if Self.testing { return base.appendingPathComponent("Looks (UI test)", isDirectory: true) }
    #endif
    return base.appendingPathComponent("Looks", isDirectory: true)
  }
  private static var indexKey: String {
    #if DEBUG
    if testing { return "myLooks.uiTest" }
    #endif
    return "myLooks"
  }
  private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(looks), forKey: Self.indexKey) }

  /// The looks an edit names (every grade's `filter`: the edit's, its pieces', its B-roll's) that are neither a filter
  /// nor a look on this device. A bare name one of our filters shares with looks people made (`Filters.sharedNames`)
  /// counts while no look of the person's by that name is here; one marked ours doesn't.
  nonisolated static func missing(in edit: Data) -> Set<String> {
    bareFilters(in: edit).filter { (Filters.named($0) == nil || Filters.sharedNames.contains($0)) && Looks.cube($0) == nil }
  }
  /// The bare names of our filters (`Filters.sharedNames`) an edit's grades carry that draw a look of the person's own on
  /// this device, each with its file's digest ("Film:ab12…"): for the saved render's stamp, so a render made while ours
  /// was drawn by that name (or with another file of theirs) isn't taken for the current one.
  nonisolated static func theirsByOurNames(in edit: Data) -> [String] {
    bareFilters(in: edit).filter { Filters.sharedNames.contains($0) }.compactMap { n in Looks.cube(n).map { "\(n):\($0.digest)" } }.sorted()
  }
  /// Every filter name an edit's grades carry (the edit's, its pieces', its B-roll's, its overlays' and filter blocks')
  /// that isn't marked ours.
  nonisolated private static func bareFilters(in edit: Data) -> Set<String> {
    var names: Set<String> = []
    func walk(_ v: Any, inGrade: Bool) {
      if let d = v as? [String: Any] {
        if inGrade, let f = d["filter"] as? String, d["filterBuiltin"] as? Bool != true { names.insert(f) }
        for (k, x) in d { walk(x, inGrade: k == "grade") }
      } else if let a = v as? [Any] { for x in a { walk(x, inGrade: false) } }
    }
    if let o = try? JSONSerialization.jsonObject(with: edit) { walk(o, inGrade: false) }
    return names
  }
  nonisolated static func missing(in doc: EditDocument?) -> Set<String> {
    guard let doc, let data = try? JSONEncoder().encode(doc) else { return [] }
    return missing(in: data)
  }

  // MARK: UI tests

  #if DEBUG
  /// A UI check (-uiPreview -uiTestLooks) keeps its looks in a folder of their own. -uiTestLooksFresh empties it;
  /// -uiTestPickLook imports a made-up look instead of going to Files.
  static let testing = ProcessInfo.processInfo.arguments.contains("-uiPreview") && ProcessInfo.processInfo.arguments.contains("-uiTestLooks")
  static let testPick = testing && ProcessInfo.processInfo.arguments.contains("-uiTestPickLook")

  private static func prepareTesting() {
    guard testing, ProcessInfo.processInfo.arguments.contains("-uiTestLooksFresh") else { return }
    UserDefaults.standard.removeObject(forKey: indexKey)
    try? FileManager.default.removeItem(at: shared.folder)
  }

  /// A made-up look that turns the picture red, as a .cube file to import.
  static func testFile() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("Red test look.cube")
    var lines = ["TITLE \"Red test look\"", "LUT_3D_SIZE 2"]
    for b in 0...1 { for g in 0...1 { for r in 0...1 { lines.append("\(0.4 + 0.6 * Double(r)) \(0.15 * Double(g)) \(0.15 * Double(b))") } } }
    try? (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    return url
  }
  #endif
}
