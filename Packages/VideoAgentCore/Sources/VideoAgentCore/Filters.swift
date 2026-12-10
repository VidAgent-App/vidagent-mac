// Built-in color filter registry.
// No filters are bundled (`all` is empty): grade by hand in Adjust, or import a .cube LUT.
import Foundation

public enum Filters {
  public struct Filter: Sendable {
    public let name: String
    public let group: String
    public let grade: EditDocument.Grade
    public let words: [String]
    public let table: String?
    public var shade: Shade? = nil
    public var cube: CubeLUT? { nil }
    public var searchItem: LibrarySearch.Item { .init(name: name, category: group, words: words) }
  }

  public struct Shade: Sendable, Equatable {
    public let depth: Double, start: Double, power: Double
    public func kept(_ r: Double, amount: Double) -> Double {
      let x = min(1, max(0, (r - start) / max(0.01, 1 - start)))
      return 1 - min(1, max(0, amount)) * depth * pow(x, power)
    }
  }

  public static let groups: [String] = []
  public static let standardAmount = 0.8
  public static let all: [Filter] = []
  public static let formerNames: [String: String] = [:]
  public static let sharedNames: Set<String> = []

  public static func named(_ name: String?) -> Filter? { nil }
  public static func shownName(_ name: String?) -> String? { name }

  public static func tileShows(_ name: String, ours: Bool, filter: String?, mine: Set<String>, marked: Bool = false) -> Bool {
    guard let filter else { return false }
    if filter == name { return !(named(name) != nil && mine.contains(name)) || marked == ours }
    return false
  }

  public static func builtIn(_ name: String?, marked: Bool) -> Filter? { nil }
}
