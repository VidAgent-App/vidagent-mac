import Foundation
import VideoAgentCore

/// An effect the person means to use, with where they want it: a note in the Plan, not an effect on the timeline.
struct PlannedEffect: Codable, Equatable, Identifiable {
  var kind: String
  var instructions = ""
  var id: String { kind }
  var name: String { CreatorEffects.template(kind)?.name ?? kind }
}

extension ProjectStore {
  func togglePlannedEffect(_ kind: String) {
    guard CreatorEffects.template(kind) != nil else { return }
    if settings.effects.contains(where: { $0.kind == kind }) {
      settings.effects.removeAll { $0.kind == kind }
    } else {
      settings.effects.append(PlannedEffect(kind: kind))
    }
    saveMeta()
  }

  @discardableResult
  func updateEffectInstructions(_ kind: String, _ text: String, save: Bool = true) -> Bool {
    guard let index = settings.effects.firstIndex(where: { $0.kind == kind }),
          settings.effects[index].instructions != text else { return false }
    settings.effects[index].instructions = text
    if save { saveMeta() }
    return true
  }
}
