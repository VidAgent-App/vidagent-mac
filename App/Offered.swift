// What this build has to offer. A library with nothing in it, and a feature whose runtime isn't in the app, are left
// out of the screens and the AI's tools rather than shown empty: caption styles are drawn by the motion runtime
// (MotionFiles), and the effects, sounds and text effects are lists the core package may leave empty.
import Foundation
import VideoAgentCore

enum Offered {
  /// Styled word captions: Auto captions' templates and Explore's caption styles. Without them Auto captions makes
  /// plain captions, drawn as typed ones are.
  static var captionStyles: Bool { MotionFiles.file("shell.html") != nil }
  /// The video effects a clip's Effects panel and Explore list.
  static var effects: Bool { !CreatorEffects.all.isEmpty || !VideoEffects.all.isEmpty }
  /// The sound effects library.
  static var sounds: Bool { !SoundLibrary.families.isEmpty }
  /// The text effect presets.
  static var textEffects: Bool { !TextEffectCatalog.all.isEmpty }

  /// An AI's tools without the ones for a library this build has none of.
  static func tools(_ all: [[String: Any]]) -> [[String: Any]] {
    var hidden: Set<String> = []
    if !effects { hidden.formUnion(["list_effects", "apply_effect", "remove_effect"]) }
    if !captionStyles { hidden.insert("style_captions") }
    return hidden.isEmpty ? all : all.filter { !hidden.contains($0["name"] as? String ?? "") }
  }
}
