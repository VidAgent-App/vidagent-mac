// Extensible color filter registry.
// Standalone builds ship with no bundled presets (grade manually in Adjust, or import a .cube LUT);
// host applications may register built-in filter catalogs through CoreExtensions.registerFilters(_:).
import Foundation

public enum Filters {
  public struct Filter: Sendable {
    public let name: String
    public let group: String
    public let grade: EditDocument.Grade
    public let words: [String]
    public let table: String?
    public var shade: Shade?

    public init(
      name: String,
      group: String,
      grade: EditDocument.Grade,
      words: [String] = [],
      table: String? = nil,
      shade: Shade? = nil
    ) {
      self.name = name
      self.group = group
      self.grade = grade
      self.words = words
      self.table = table
      self.shade = shade
    }

    public var cube: CubeLUT? { table.flatMap { CoreExtensions.filters.cube($0) } }
    public var searchItem: LibrarySearch.Item { .init(name: name, category: group, words: words) }
  }

  public struct Shade: Sendable, Equatable {
    public let depth: Double, start: Double, power: Double

    public init(depth: Double, start: Double, power: Double) {
      self.depth = depth
      self.start = start
      self.power = power
    }

    public func kept(_ r: Double, amount: Double) -> Double {
      let x = min(1, max(0, (r - start) / max(0.01, 1 - start)))
      return 1 - min(1, max(0, amount)) * depth * pow(x, power)
    }
  }

  public static var groups: [String] { CoreExtensions.filters.groups }
  public static let standardAmount = 0.8
  public static var all: [Filter] { CoreExtensions.filters.all }
  public static var formerNames: [String: String] { CoreExtensions.filters.formerNames }
  public static var sharedNames: Set<String> { CoreExtensions.filters.sharedNames }

  public static func named(_ name: String?) -> Filter? {
    name.flatMap { n in
      CoreExtensions.filter(named: n) ?? formerNames[n].flatMap { CoreExtensions.filter(named: $0) }
    }
  }

  public static func shownName(_ name: String?) -> String? {
    name.map { formerNames[$0] ?? $0 }
  }

  public static func tileShows(_ name: String, ours: Bool, filter: String?, mine: Set<String>, marked: Bool = false) -> Bool {
    guard let filter else { return false }
    if filter == name { return !(named(name) != nil && mine.contains(name)) || marked == ours }
    return ours && formerNames[filter] == name && (marked || !mine.contains(filter))
  }

  public static func builtIn(_ name: String?, marked: Bool) -> Filter? {
    guard let f = named(name) else { return nil }
    return marked || Looks.cube(name) == nil ? f : nil
  }
}
