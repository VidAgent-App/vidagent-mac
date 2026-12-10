// Telling the editor's keys from typing: ⌘C, ⌘V and the plain letter keys go to a text field or text view that has
// the keyboard, not to the timeline.
import SwiftUI
import UIKit

/// The editor's own ⌘C and ⌘V give way to words being typed: a text field or text view that has the keyboard gets the key's
/// action (Copy or Paste) as it would without the editor's.
enum TypingKeys {
  fileprivate static weak var found: UIResponder?
  /// Whether words are being typed: the first responder takes text.
  static var typing: Bool {
    found = nil
    UIApplication.shared.sendAction(#selector(UIResponder.vaMarkFirstResponder), to: nil, from: nil, for: nil)
    defer { found = nil }
    return found is UITextInput
  }
  /// What has the keyboard (a text field, the chat's box), if anything.
  static var firstResponder: UIResponder? {
    found = nil
    UIApplication.shared.sendAction(#selector(UIResponder.vaMarkFirstResponder), to: nil, from: nil, for: nil)
    defer { found = nil }
    return found
  }
  /// `action` sent to the words being typed, if any: true when it was.
  static func handOver(_ action: Selector) -> Bool {
    guard typing else { return false }
    UIApplication.shared.sendAction(action, to: nil, from: nil, for: nil)
    return true
  }
}

extension UIResponder {
  @objc fileprivate func vaMarkFirstResponder() { TypingKeys.found = self }
}
