// The Mac plan prompt. Shift+Return inserts a line. Return alone is Done and does not. A prompt saved from
// outside the field is applied only while the field is not editing: writing it back in the same turn the field
// resigns is what left the text view unable to type or delete on the next click.
import Foundation

public enum PlanPromptEditing {
  /// `true` when the replacement may go into the field. A newline goes in only while Shift is held.
  public static func insertsNewline(replacement: String, shiftHeld: Bool) -> Bool {
    guard replacement == "\n" || replacement == "\r" else { return true }
    return shiftHeld
  }

  /// Shift on the key event, or Shift reported by the system at the moment Return is handled.
  public static func shiftHeld(press: Bool, system: Bool) -> Bool { press || system }

  /// The field's text after something else wrote the prompt. Unchanged while editing.
  public static func promptAfterExternalSave(editing: Bool, current: String, incoming: String) -> String {
    guard !editing, current != incoming else { return current }
    return incoming
  }

  /// The text view takes an outside string only when it is idle: not editing, and not composing marked text.
  public static func shouldAssignText(isFirstResponder: Bool, hasMarkedText: Bool, current: String, incoming: String) -> Bool {
    !hasMarkedText && !isFirstResponder && current != incoming
  }

  /// What gets stored. Spaces and newlines at the ends go; a line break in the middle stays.
  public static func trimmedForSave(_ raw: String) -> String {
    raw.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
