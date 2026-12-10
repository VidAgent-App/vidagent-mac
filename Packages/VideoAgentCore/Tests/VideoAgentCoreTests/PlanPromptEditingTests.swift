import Testing
@testable import VideoAgentCore

struct PlanPromptEditingTests {
  @Test func shiftReturnInsertsALine() {
    #expect(PlanPromptEditing.insertsNewline(replacement: "\n", shiftHeld: true))
    #expect(PlanPromptEditing.insertsNewline(replacement: "\r", shiftHeld: true))
    #expect(PlanPromptEditing.shiftHeld(press: true, system: false))
    #expect(PlanPromptEditing.shiftHeld(press: false, system: true))
  }

  @Test func returnAloneDoesNotInsertALine() {
    #expect(!PlanPromptEditing.insertsNewline(replacement: "\n", shiftHeld: false))
    #expect(!PlanPromptEditing.insertsNewline(replacement: "\r", shiftHeld: false))
    #expect(!PlanPromptEditing.shiftHeld(press: false, system: false))
  }

  @Test func otherTypingIsLeftAlone() {
    #expect(PlanPromptEditing.insertsNewline(replacement: "a", shiftHeld: false))
    #expect(PlanPromptEditing.insertsNewline(replacement: "", shiftHeld: false))
    #expect(PlanPromptEditing.insertsNewline(replacement: "Alpha", shiftHeld: false))
  }

  @Test func externalSaveStaysOutWhileEditing() {
    #expect(PlanPromptEditing.promptAfterExternalSave(editing: true, current: "Alpha\nBeta", incoming: "Alpha") == "Alpha\nBeta")
    #expect(PlanPromptEditing.promptAfterExternalSave(editing: false, current: "Alpha", incoming: "Alpha\nBeta") == "Alpha\nBeta")
    #expect(PlanPromptEditing.promptAfterExternalSave(editing: false, current: "Alpha", incoming: "Alpha") == "Alpha")
  }

  @Test func textViewTakesAnOutsideStringOnlyWhenIdle() {
    #expect(!PlanPromptEditing.shouldAssignText(isFirstResponder: true, hasMarkedText: false, current: "Alpha", incoming: "Alpha\nBeta"))
    #expect(!PlanPromptEditing.shouldAssignText(isFirstResponder: false, hasMarkedText: true, current: "Alpha", incoming: "Beta"))
    #expect(!PlanPromptEditing.shouldAssignText(isFirstResponder: false, hasMarkedText: false, current: "Alpha", incoming: "Alpha"))
    #expect(PlanPromptEditing.shouldAssignText(isFirstResponder: false, hasMarkedText: false, current: "Alpha", incoming: "Alpha\nBeta"))
  }

  @Test func saveKeepsALineBreakInTheMiddle() {
    #expect(PlanPromptEditing.trimmedForSave("  Alpha\nBeta  \n") == "Alpha\nBeta")
    #expect(PlanPromptEditing.trimmedForSave("\nAlpha\n") == "Alpha")
    #expect(PlanPromptEditing.trimmedForSave("Alpha\n\nBeta") == "Alpha\n\nBeta")
  }
}
