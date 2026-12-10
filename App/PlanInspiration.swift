import Foundation

/// A clip the person added as a reference for the look they want, with what they like about it. It stays in the
/// project's media library so the AI tools on this Mac (inspect_inspiration) can look at it.
struct PlanInspiration: Codable, Equatable, Identifiable {
  var id: String
  var note = ""
}

extension ProjectStore {
  func updateCreativeBrief(_ text: String) {
    guard settings.creativeBrief != text else { return }
    settings.creativeBrief = text
    saveMeta()
  }

  func updateInspirationNote(_ id: String, _ text: String) {
    guard let i = settings.inspiration.firstIndex(where: { $0.id == id }), settings.inspiration[i].note != text else { return }
    settings.inspiration[i].note = text
    saveMeta()
  }

  @discardableResult func pruneInspiration() -> Bool {
    let available = Set(clips.filter { FileManager.default.fileExists(atPath: $0.file.path) }.map(\.id))
    var seen = Set<String>()
    let refs = settings.inspiration.filter { available.contains($0.id) && seen.insert($0.id).inserted }
    guard refs != settings.inspiration else { return false }
    settings.inspiration = refs
    return true
  }
}
