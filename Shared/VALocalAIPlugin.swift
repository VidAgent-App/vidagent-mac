// Shared Objective-C bridge protocol between the Mac Catalyst app (`VidAgent`) and its embedded native macOS AppKit
// plug-in (`PlugIns/VidAgentLocalAI.bundle`). Keeps all cross-boundary types pure Foundation for clean Catalyst interop.
import Foundation

@objc(VALocalAIPlugin)
public protocol VALocalAIPlugin: NSObjectProtocol {
  @objc func detectProviders(_ reply: @escaping (NSDictionary) -> Void)
  @objc func discoverModels(_ providerID: NSString, reply: @escaping (NSDictionary) -> Void)
  @objc func signInProvider(_ providerID: NSString, apiKey: NSString?, onOutput: @escaping (NSString) -> Void, onDone: @escaping (NSDictionary) -> Void) -> NSString
  @objc func sendSignInInput(_ runID: NSString, text: NSString) -> Bool
  @objc func clearAPIKey(_ providerID: NSString, onDone: @escaping (NSDictionary) -> Void)
  @objc func setCustomBinaryPath(_ providerID: NSString, path: NSString?, onDone: @escaping (NSDictionary) -> Void)
  @objc func runPrompt(_ request: NSDictionary, onEvent: @escaping (NSDictionary) -> Void, onDone: @escaping (NSDictionary) -> Void) -> NSString
  @objc func cancelRun(_ runID: NSString)
  @objc func cancelAll()
}
