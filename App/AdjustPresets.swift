// Adjust's saved presets: sets of slider values, kept on this device.
import Foundation
import Observation
import VideoAgentCore

@MainActor @Observable
final class AdjustPresets {
  static let shared = AdjustPresets()

  /// One saved set: Adjust's sliders by field (Adjust.keys) and its HSL, Graphs and Color wheel (Adjust.mapKeys), as a
  /// piece's `adjust` and `maps` hold them.
  struct Preset: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var values: [String: Double]
    var maps: [String: [String: [Double]]]
  }

  private(set) var list: [Preset] = []
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private let key = "adjustPresets"

  private static var isUIPreview: Bool {
    #if DEBUG
    return ProcessInfo.processInfo.arguments.contains("-uiPreview")
    #else
    return false
    #endif
  }

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    if let data = defaults.data(forKey: key), let saved = try? JSONDecoder().decode([Preset].self, from: data) { list = saved }
    if Self.isUIPreview { list = [] }
  }

  /// The next name: "Preset" and one more than the highest number used so far.
  var nextName: String {
    let used = list.compactMap { p -> Int? in
      guard p.name.hasPrefix("Preset ") else { return nil }
      return Int(p.name.dropFirst(7))
    }
    return "Preset \((used.max() ?? 0) + 1)"
  }

  /// Saves these values as a new preset, last in the list.
  @discardableResult
  func save(name: String? = nil, values: [String: Double], maps: [String: [String: [Double]]]) -> Preset {
    let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let finalName = trimmed.isEmpty ? nextName : String(trimmed.prefix(40))
    let p = Preset(id: String(UUID().uuidString.prefix(8)).lowercased(), name: finalName, values: values, maps: maps)
    list.append(p)
    write()
    return p
  }

  func rename(_ id: String, to name: String) {
    let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty, let i = list.firstIndex(where: { $0.id == id }) else { return }
    list[i].name = String(name.prefix(40))
    write()
  }

  func remove(_ id: String) {
    list.removeAll { $0.id == id }
    write()
  }

  /// The preset these values are, if one is (the tile shown as picked).
  func matching(values: [String: Double], maps: [String: [String: [Double]]]) -> Preset? {
    let v = Self.trimmed(values)
    return list.first { Self.trimmed($0.values) == v && $0.maps == maps }
  }

  /// Without the sliders at rest, so a clip with nothing adjusted and an empty set compare equal.
  static func trimmed(_ values: [String: Double]) -> [String: Double] { values.filter { $0.value != Adjust.resting($0.key) } }
  /// Whether anything is adjusted (Save as preset is lit).
  static func adjusted(_ values: [String: Double], maps: [String: [String: [Double]]]) -> Bool {
    !trimmed(values).isEmpty || maps.contains { $0.key != "smart" && !$0.value.isEmpty }
  }

  private func write() {
    #if DEBUG
    if ProcessInfo.processInfo.arguments.contains("-uiPreview") { return }   // (a UI check leaves the device's own presets alone)
    #endif
    if let data = try? JSONEncoder().encode(list) { defaults.set(data, forKey: key) }
  }
}
