// The AI Edit window on Mac Catalyst: AI Edit popped out of the editor's 360pt right rail into its own window (on a
// second monitor, say), and docked back into the rail with one click. FrontProbe and RenderHost leave it out of their
// user-window lists so it never interferes with project-window routing or reopen behavior.
import SwiftUI
import UIKit

struct MacAIEditWindow: View {
  static let id = "ai-edit"
  static let windowTitle = "AI Edit"

  @MainActor private static let windows = NSHashTable<UIWindow>.weakObjects()

  @MainActor static func registerWindow(_ window: UIWindow) {
    windows.add(window)
    window.windowScene?.title = windowTitle
  }

  @MainActor static func unregisterWindow(_ window: UIWindow) {
    windows.remove(window)
  }

  @MainActor static func isAIEditWindow(_ window: UIWindow) -> Bool {
    windows.contains(window) || window.windowScene?.title == windowTitle
  }

  @MainActor @discardableResult
  static func focusExistingIfOpen() -> Bool {
    guard let existing = windows.allObjects.first(where: { $0.windowScene != nil }),
          let session = existing.windowScene?.session else { return false }
    UIApplication.shared.requestSceneSessionActivation(session, userActivity: nil, options: nil, errorHandler: nil)
    return true
  }

  @MainActor static func closeExistingIfOpen() {
    for window in windows.allObjects {
      if let session = window.windowScene?.session {
        UIApplication.shared.requestSceneSessionDestruction(session, options: nil, errorHandler: nil)
      }
    }
  }

  /// Holds the live editor session currently bound to the popped-out AI Edit window.
  @MainActor @Observable final class Host {
    static let shared = Host()
    weak var model: TimelineEditorModel?
    weak var desktop: MacEditorState?
    weak var manager: LocalAIManager?
    var estimating = false
    var textStyling = false
    @ObservationIgnored var onCloseTextPanel: () -> Void = {}
    @ObservationIgnored var onReloadFromStore: ((Bool, String?) -> Void)?
    private(set) var revision = 0

    func bind(
      model: TimelineEditorModel,
      desktop: MacEditorState,
      manager: LocalAIManager,
      estimating: Bool,
      textStyling: Bool,
      onCloseTextPanel: @escaping () -> Void,
      onReloadFromStore: ((Bool, String?) -> Void)?
    ) {
      if let previous = self.desktop, previous !== desktop {
        previous.aiChatPoppedOut = false
      }
      self.model = model
      self.desktop = desktop
      self.manager = manager
      self.estimating = estimating
      self.textStyling = textStyling
      self.onCloseTextPanel = onCloseTextPanel
      self.onReloadFromStore = onReloadFromStore
      revision &+= 1
    }

    func syncIfBound(model: TimelineEditorModel, estimating: Bool, textStyling: Bool) {
      guard self.model === model else { return }
      if self.estimating != estimating || self.textStyling != textStyling {
        self.estimating = estimating
        self.textStyling = textStyling
        revision &+= 1
      }
    }

    func unbind(ifMatching model: TimelineEditorModel) {
      guard self.model === model else { return }
      self.desktop?.aiChatPoppedOut = false
      self.model = nil
      self.desktop = nil
      self.manager = nil
      self.onReloadFromStore = nil
      revision &+= 1
    }

    func clearForLock() {
      model = nil
      desktop = nil
      manager = nil
      onReloadFromStore = nil
      revision &+= 1
    }
  }

  @Environment(\.dismiss) private var dismiss
  @AppStorage(Appearance.key) private var appearance = Appearance.system
  private var host: Host { .shared }

  var body: some View {
    let _ = host.revision
    Group {
      if EditorHostRuntime.shared.isMenuLocked {
        if let gate = EditorHostRuntime.shared.accessGateOverlay() {
          gate
        } else {
          VStack(spacing: 10) {
            Image(systemName: "lock.fill").font(.system(size: 28)).foregroundStyle(MacTheme.textSecondary)
            Text("AI Edit is unavailable right now.").font(.subheadline).foregroundStyle(MacTheme.textSecondary)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
      } else if let model = host.model, !model.closed,
                let desktop = host.desktop,
                let manager = host.manager {
        MacEditPilotPanel(
          model: model,
          desktop: desktop,
          manager: manager,
          estimating: host.estimating,
          textStyling: host.textStyling,
          onCloseTextPanel: host.onCloseTextPanel,
          onReloadFromStore: host.onReloadFromStore,
          isPoppedOut: true,
          onDockBack: {
            desktop.aiChatPoppedOut = false
            desktop.aiChatDocked = true
            desktop.showAIChat = true
            desktop.persistPaneSizes()
            MacAIEditWindow.closeExistingIfOpen()
            dismiss()
          }
        )
      } else {
        VStack(spacing: 12) {
          Image(systemName: "sparkles")
            .font(.system(size: 30, weight: .light))
            .foregroundStyle(MacTheme.accentText)
          Text("No Timeline Open")
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(MacTheme.textPrimary)
          Text("Open a video project in VidAgent to direct edits from this window.")
            .font(.system(size: 12))
            .foregroundStyle(MacTheme.textSecondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 280)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .frame(minWidth: 360, idealWidth: 420, minHeight: 520, idealHeight: 720)
    .background(MacTheme.panelBg)
    .background(MacAIEditWindowProbe(onClose: {
      if let d = Host.shared.desktop, d.aiChatPoppedOut {
        d.aiChatPoppedOut = false
      }
    }))
    .macControls()
    .onAppear {
      Appearance.apply(appearance)
    }
  }
}

private struct MacAIEditWindowProbe: UIViewRepresentable {
  let onClose: () -> Void

  final class ProbeView: UIView {
    private weak var registeredWindow: UIWindow?
    var onClose: (() -> Void)?

    override func didMoveToWindow() {
      super.didMoveToWindow()
      if let old = registeredWindow, old !== window {
        MacAIEditWindow.unregisterWindow(old)
      }
      registeredWindow = window
      if let window {
        MacAIEditWindow.registerWindow(window)
      }
    }

    func tearDown() {
      if let old = registeredWindow {
        MacAIEditWindow.unregisterWindow(old)
        registeredWindow = nil
      }
      onClose?()
    }
  }

  func makeUIView(context: Context) -> ProbeView {
    let v = ProbeView()
    v.isUserInteractionEnabled = false
    v.onClose = onClose
    return v
  }
  func updateUIView(_ uiView: ProbeView, context: Context) {
    uiView.onClose = onClose
  }
  static func dismantleUIView(_ uiView: ProbeView, coordinator: ()) {
    uiView.tearDown()
  }
}
