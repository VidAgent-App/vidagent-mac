import Foundation
import VideoAgentCore

/// Preserve the full JSON document (including captions, blocks and future fields) when changing one effect.
enum EffectEditing {
  @MainActor
  static func read(_ store: ProjectStore) throws -> (object: [String: Any], document: EditDocument) {
    let data = try Data(contentsOf: store.editURL)
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw RenderErrorText("This video has no editable timeline yet.") }
    return (object, try EditDocument.decode(data))
  }
  static func updating(_ object: [String: Any], effect: EditDocument.CreatorEffect, remove: Bool = false) throws -> [String: Any] {
    var result = object
    var entries = (object["creatorEffects"] as? [[String: Any]]) ?? []
    let index = entries.firstIndex { $0["id"] as? String == effect.id }
    entries.removeAll { $0["id"] as? String == effect.id }
    if !remove {
      let entry = try JSONSerialization.jsonObject(with: JSONEncoder().encode(effect)) as! [String: Any]
      entries.insert(entry, at: min(index ?? entries.count, entries.count))
    }
    result["creatorEffects"] = entries
    return result
  }
  @MainActor
  static func save(_ object: [String: Any], store: ProjectStore) throws {
    let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    let doc = try EditDocument.decode(data)
    try CreatorEffects.validate(doc.creatorEffects, duration: doc.duration, media: Set(store.media.keys))
    try store.saveEditChecked(object)
  }
}
