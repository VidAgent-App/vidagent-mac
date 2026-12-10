// Adding a group: its file, then one line in each of the three lists below.
import Foundation

extension LocalTimelineBridge {
  nonisolated static var extendedToolDefinitions: [[String: Any]] {
    workspaceToolDefinitions + textToolDefinitions + captionToolDefinitions + effectToolDefinitions + layoutToolDefinitions + mediaToolDefinitions
      + guideToolDefinitions + nleInspectorToolDefinitions
  }

  static var extendedToolGuidelines: String {
    [workspaceToolGuideline, textToolGuideline, captionToolGuideline, effectToolGuideline, layoutToolGuideline, mediaToolGuideline,
     guideToolGuideline, nleInspectorToolGuideline]
      .filter { !$0.isEmpty }
      .joined(separator: "\n")
  }

  func runExtendedTool(name: String, args: [String: Any], model: TimelineEditorModel, desktop: MacEditorState) async -> ToolOutcome? {
    if let out = await runWorkspaceTool(name: name, args: args, model: model, desktop: desktop) { return out }
    if let out = await runTextTool(name: name, args: args, model: model, desktop: desktop) { return out }
    if let out = await runEffectTool(name: name, args: args, model: model, desktop: desktop) { return out }
    if let out = await runCaptionTool(name: name, args: args, model: model, desktop: desktop) { return out }
    if let out = await runLayoutTool(name: name, args: args, model: model, desktop: desktop) { return out }
    if let out = await runMediaTool(name: name, args: args, model: model, desktop: desktop) { return out }
    if let out = await runGuideTool(name: name, args: args, model: model, desktop: desktop) { return out }
    if let out = await runNLEInspectorTool(name: name, args: args, model: model, desktop: desktop) { return out }
    return nil
  }
}
