// Edit Pilot, the Mac editor's AI chat: the corner button that opens it (⌘I, as the top bar's button does), and the
// panel, shown as a floating card in the editor's right corner, docked as a full-height side panel, or in its own window
// (MacAIEditWindow). The panel holds the header with the providers and MCP buttons, a strip with the playhead and
// selection, the setup card for a provider's command-line tool, the one-time notice, the chat with each turn's tool
// steps and Undo turn, and the composer with the model, effort and ask-before-editing pickers.
import SwiftUI
import UniformTypeIdentifiers
import VideoAgentCore

struct MacEditPilotCornerButton: View {
  let activeProvider: LocalAIProviderID
  let isWorking: Bool
  let action: () -> Void

  @State private var hovering = false

  var body: some View {
    Button(action: action) {
      HStack(spacing: 7) {
        ZStack {
          Circle()
            .fill(
              LinearGradient(
                colors: [MacTheme.accent, Color(red: 0.22, green: 0.56, blue: 0.88)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              )
            )
            .frame(width: 24, height: 24)
          if isWorking {
            ProgressView()
              .controlSize(.mini)
              .tint(.white)
          } else {
            Image(systemName: "sparkles")
              .font(.system(size: 11.5, weight: .bold))
              .foregroundStyle(.white)
          }
        }

        VStack(alignment: .leading, spacing: 0.5) {
          Text("AI Edit")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
          Text(isWorking ? "Editing…" : activeProvider.displayName)
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(MacTheme.accent)
        }
      }
      .padding(.leading, 6)
      .padding(.trailing, 12)
      .padding(.vertical, 6)
      .background(
        Capsule()
          .fill(Color(red: 0.14, green: 0.15, blue: 0.17).opacity(hovering ? 0.98 : 0.94))
      )
      .overlay(
        Capsule()
          .strokeBorder(
            LinearGradient(
              colors: [MacTheme.accent.opacity(hovering ? 0.85 : 0.55), Color.white.opacity(0.14)],
              startPoint: .topLeading,
              endPoint: .bottomTrailing
            ),
            lineWidth: 1
          )
      )
      .shadow(color: .black.opacity(0.45), radius: 12, x: 0, y: 6)
    }
    .buttonStyle(.plain)
    .onHover { hovering = $0 }
    .help("Open AI Edit (⌘I)")
    .accessibilityLabel("AI Edit")
    .accessibilityIdentifier("mac.editPilotCornerButton")
  }
}

/// Main Edit Pilot side-chat view — renders identically as either a floating right-corner popover or a docked drawer.
struct MacEditPilotPanel: View {
  let model: TimelineEditorModel
  @Bindable var desktop: MacEditorState
  @Bindable var manager: LocalAIManager
  let estimating: Bool
  let textStyling: Bool
  let onCloseTextPanel: () -> Void
  let onReloadFromStore: ((Bool, String?) -> Void)?
  var isPoppedOut: Bool = false
  var onDockBack: (() -> Void)? = nil

  @Environment(\.openWindow) private var openWindow

  private struct ConnectionsSheetTarget: Identifiable {
    let id = UUID()
    let provider: LocalAIProviderID
    let tab: MacConnectionsTab
  }

  @State private var draft = ""
  @State private var showModelPicker = false
  @State private var showChatList = false
  @State private var expandedSteps: Set<UUID> = []
  @State private var suggestionIndex = 0
  @State private var suggestionsDismissedFor: String?
  @State private var revertRefused = false
  @State private var connectionsTarget: ConnectionsSheetTarget? = nil
  @State private var showAPIKeyField = false
  @State private var apiKeyInput = ""
  @State private var showLogDetails = false
  @State private var composerFocused = false
  @State private var dictation = ChatDictationRecorder()
  @State private var analysis = AnalysisRunner.shared
  @State private var pendingPromptForPrepare: String? = nil
  @State private var skippedPreparePrompt = false
  @State private var attachingImageFile = false

  private static let quickPrompts: [(label: String, icon: String, prompt: String)] = [
    ("Cut silences", "scissors", "Remove silences and long pauses over 0.5s across the timeline to tighten the pacing."),
    ("Add captions", "captions.bubble", "Generate clean on-device captions for this video with keyword highlights."),
    ("Duck music", "waveform.path.ecg", "Auto-duck the background music tracks smoothly underneath speech."),
    ("Add title", "textformat", "Add a bold opening title at the current playhead that fits this video."),
    ("Color polish", "slider.horizontal.3", "Give the clips a clean, balanced cinematic color polish with subtle contrast and warmth."),
    ("Smooth cuts", "rectangle.on.rectangle.angled", "Add short cross-dissolve transitions between cuts.")
  ]

  var body: some View {
    VStack(spacing: 0) {
      headerBar
      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      liveContextStrip
      Rectangle().fill(MacTheme.subtleLine).frame(height: 1)

      prepareForAIBanner

      if let pending = manager.pendingConsent {
        consentBanner(pending: pending)
      }

      localProviderBody
    }
    .background(MacTheme.panelBg)
    .accessibilityIdentifier("mac.editPilotPanel")
    .fileImporter(isPresented: $attachingImageFile, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
      guard case .success(let urls) = result else { return }
      for url in urls.prefix(4) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        if let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
          manager.addAttachment(img)
        }
      }
    }
    .sheet(item: $connectionsTarget) { target in
      MacProvidersConnectionSheet(manager: manager, initialProvider: target.provider, initialTab: target.tab)
    }
    .alert("Can't revert from here", isPresented: $revertRefused) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("The undo history no longer reaches back to that message unchanged. Use ⌘Z to step back instead.")
    }
    .alert(
      "Prepare \(model.store.aiUnpreparedClipCount) \(model.store.aiUnpreparedClipCount == 1 ? "clip" : "clips") for AI?",
      isPresented: Binding(get: { pendingPromptForPrepare != nil }, set: { if !$0 { pendingPromptForPrepare = nil } })
    ) {
      Button("Prepare & Send") {
        let prompt = pendingPromptForPrepare
        pendingPromptForPrepare = nil
        analysis.prepareForAI(model.store)
        if let prompt { dispatchPreparedPrompt(prompt) }
      }
      Button("Send Without Preparing") {
        let prompt = pendingPromptForPrepare
        pendingPromptForPrepare = nil
        skippedPreparePrompt = true
        if let prompt { dispatchPreparedPrompt(prompt) }
      }
      Button("Cancel", role: .cancel) {
        if let prompt = pendingPromptForPrepare, draft.isEmpty { draft = prompt }
        pendingPromptForPrepare = nil
      }
    } message: {
      Text("Preparing reads speech, faces, and labels once and keeps them with the project. You can also send without preparing.")
    }
    .onAppear {
      takeFocusIfAsked()
    }
    .onChange(of: desktop.editPilotWantsFocus) { _, _ in takeFocusIfAsked() }
  }

  private func takeFocusIfAsked() {
    guard desktop.editPilotWantsFocus else { return }
    desktop.editPilotWantsFocus = false
    composerFocused = true
  }

  private func openConnections(for provider: LocalAIProviderID, tab: MacConnectionsTab = .providers) {
    let destination = ConnectionsSheetTarget(provider: provider, tab: tab)
    if showModelPicker {
      // Wait for UIKit popover dismissal before presenting the sheet so Mac Catalyst never drops the transition.
      showModelPicker = false
      Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(220))
        connectionsTarget = destination
      }
    } else {
      connectionsTarget = destination
    }
  }

  // MARK: - Header Bar

  private var headerBar: some View {
    HStack(spacing: 6) {
      HStack(spacing: 6) {
        ZStack {
          RoundedRectangle(cornerRadius: 5)
            .fill(MacTheme.accent.opacity(0.18))
            .frame(width: 22, height: 22)
          Image(systemName: "sparkles")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MacTheme.accent)
        }
        VStack(alignment: .leading, spacing: 0) {
          Text("AI Edit")
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
          if !manager.currentChatTitle.isEmpty {
            Text(manager.currentChatTitle)
              .font(.system(size: 9.5))
              .foregroundStyle(MacTheme.textMuted)
              .lineLimit(1)
              .truncationMode(.tail)
          }
        }
      }
      .layoutPriority(-1)

      Spacer(minLength: 4)

      // Providers & Models sheet button
      Button {
        openConnections(for: manager.selectedProvider, tab: .providers)
      } label: {
        HStack(spacing: 4) {
          Image(systemName: "point.3.connected.trianglepath.dotted")
            .font(.system(size: 10, weight: .semibold))
          Text("Providers")
            .font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundStyle(MacTheme.textSecondary)
        .padding(.horizontal, 7)
        .frame(height: 24)
        .background(MacTheme.controlBg.opacity(0.75), in: RoundedRectangle(cornerRadius: 5))
      }
      .buttonStyle(.plain)
      .help("Connect & manage AI providers and models")
      .accessibilityIdentifier("mac.editPilotConnectionsButton")

      // MCP button: the connections sheet on its MCP tab
      Button {
        openConnections(for: manager.selectedProvider, tab: .mcp)
      } label: {
        HStack(spacing: 4) {
          Image(systemName: "cable.connector")
            .font(.system(size: 10, weight: .semibold))
          Text("MCP")
            .font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundStyle(LocalConnector.shared.on ? MacTheme.accent : MacTheme.textSecondary)
        .padding(.horizontal, 7)
        .frame(height: 24)
        .background(
          (LocalConnector.shared.on ? MacTheme.accent.opacity(0.14) : MacTheme.controlBg.opacity(0.75)),
          in: RoundedRectangle(cornerRadius: 5)
        )
      }
      .buttonStyle(.plain)
      .help("Connect Antigravity, Claude Desktop, Claude Code, Codex, Cursor, Gemini CLI, or any MCP app")
      .accessibilityIdentifier("mac.editPilotMCPButton")

      Button {
        showChatList.toggle()
      } label: {
        Image(systemName: "clock.arrow.circlepath")
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(showChatList ? MacTheme.accent : MacTheme.textSecondary)
          .frame(width: 24, height: 24)
          .background(MacTheme.controlBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 5))
      }
      .buttonStyle(.plain)
      .help("This video's chats")
      .accessibilityLabel("Chats")
      .accessibilityIdentifier("mac.editPilotChatsButton")
      .popover(isPresented: $showChatList, arrowEdge: .top) {
        MacEditPilotChatList(manager: manager, onDismiss: { showChatList = false })
      }

      if !manager.messages.isEmpty {
        Button {
          manager.newConversation()
        } label: {
          Image(systemName: "square.and.pencil")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 24, height: 24)
            .background(MacTheme.controlBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help("New chat (⇧⌘L)")
        .accessibilityLabel("New chat")
      }

      Menu {
        Button {
          openConnections(for: manager.selectedProvider, tab: .providers)
        } label: {
          Label("Connect AI providers & models…", systemImage: "point.3.connected.trianglepath.dotted")
        }
        Button {
          openConnections(for: manager.selectedProvider, tab: .mcp)
        } label: {
          Label("External apps (MCP)…", systemImage: "cable.connector")
        }
        Button {
          manager.refreshProviders()
        } label: {
          Label("Re-scan CLIs & live models", systemImage: "arrow.clockwise")
        }
        if manager.activeStatus.hasAPIKey {
          Button(role: .destructive) {
            manager.clearAPIKey(manager.selectedProvider)
          } label: {
            Label("Remove saved \(manager.selectedProvider.displayName) API key", systemImage: "key.slash")
          }
        }
        if LocalAIConsent.shared.granted {
          Button {
            LocalAIConsent.shared.reset()
          } label: {
            Label("Reset local AI privacy consent", systemImage: "hand.raised")
          }
        }
      } label: {
        Image(systemName: "ellipsis")
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(MacTheme.textSecondary)
          .frame(width: 24, height: 24)
          .background(MacTheme.controlBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 5))
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .help("More AI Edit options")

      if isPoppedOut {
        Button {
          onDockBack?()
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "sidebar.right")
              .font(.system(size: 10.5, weight: .semibold))
            Text("Dock")
              .font(.system(size: 10.5, weight: .semibold))
          }
          .foregroundStyle(MacTheme.accentText)
          .padding(.horizontal, 7)
          .frame(height: 24)
          .background(MacTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help("Dock AI Edit back into the editor rail")
        .accessibilityIdentifier("mac.editPilotDockBack")
      } else {
        Button {
          MacAIEditWindow.Host.shared.bind(
            model: model,
            desktop: desktop,
            manager: manager,
            estimating: estimating,
            textStyling: textStyling,
            onCloseTextPanel: onCloseTextPanel,
            onReloadFromStore: onReloadFromStore
          )
          desktop.aiChatPoppedOut = true
          if !MacAIEditWindow.focusExistingIfOpen() {
            openWindow(id: MacAIEditWindow.id)
          }
        } label: {
          Image(systemName: "arrow.up.forward.square")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 24, height: 24)
            .background(MacTheme.controlBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help("Pop out AI Edit into a separate window")
        .accessibilityLabel("Pop out AI Edit")
        .accessibilityIdentifier("mac.editPilotPopOut")

        Button {
          withAnimation(.easeInOut(duration: 0.18)) {
            desktop.aiChatDocked.toggle()
            desktop.persistPaneSizes()
          }
        } label: {
          Image(systemName: desktop.aiChatDocked ? "rectangle.inset.bottomright.filled" : "sidebar.right")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 24, height: 24)
            .background(MacTheme.controlBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help(desktop.aiChatDocked ? "Float in right corner" : "Dock as right side panel (windows ≥ 1180pt)")
        .accessibilityLabel(desktop.aiChatDocked ? "Float panel" : "Dock panel")

        Button {
          withAnimation(.easeInOut(duration: 0.18)) {
            desktop.showAIChat = false
          }
        } label: {
          Image(systemName: "xmark")
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 24, height: 24)
            .background(MacTheme.controlBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help("Close AI Edit (⌘I)")
        .accessibilityLabel("Close AI Edit")
      }
    }
    .padding(.horizontal, 10)
    .frame(height: 40)
    .background(MacTheme.headerBg)
  }

  // MARK: - Live Timeline Context Strip

  private var liveContextStrip: some View {
    MacEditPilotLiveContextStrip(model: model, desktop: desktop) {
      openConnections(for: manager.selectedProvider, tab: .mcp)
    }
  }

  // MARK: - Local Provider Body

  private var localProviderBody: some View {
    VStack(spacing: 0) {
      if let step = manager.outsideStep {
        // another app editing this video through the local connector (LocalConnector.swift); ⌘Z undoes it
        HStack(spacing: 7) {
          if step.status == .running { ProgressView().controlSize(.mini) } else {
            Image(systemName: step.status == .failed ? "exclamationmark.circle" : "arrow.down.left.circle")
              .font(.system(size: 11, weight: .semibold))
          }
          Text("Another app on this Mac: \(step.summary)")
            .font(.system(size: 11.5, weight: .medium))
            .lineLimit(1).truncationMode(.tail)
          Spacer(minLength: 0)
        }
        .foregroundStyle(MacTheme.textSecondary)
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(MacTheme.panelBg)
        .accessibilityIdentifier("mac.editPilotOutsideStep")
      }

      if !manager.pluginAvailable {
        pluginUnavailableCard
      } else if !manager.activeStatus.ready {
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            providerSetupCard(for: manager.selectedProvider, status: manager.activeStatus)
          }
          .padding(12)
        }
      } else {
        conversationScrollView
      }

      Rectangle().fill(MacTheme.hairline).frame(height: 1)
      composerArea
    }
  }

  private var conversationScrollView: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 12) {
          if manager.messages.isEmpty {
            emptyStateView
          } else {
            ForEach(manager.messages) { msg in
              messageBubble(msg).id(msg.id)
            }
          }
          if manager.working {
            HStack(spacing: 8) {
              ProgressView().controlSize(.small).tint(MacTheme.accent)
              Text(manager.statusHint.isEmpty ? "Working…" : manager.statusHint)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(MacTheme.textSecondary)
                .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(MacTheme.controlBg.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            .id("working-indicator")
          }
        }
        .padding(12)
      }
      .onChange(of: manager.messages.count) { _, _ in
        withAnimation(.easeOut(duration: 0.16)) {
          proxy.scrollTo(manager.messages.last?.id, anchor: .bottom)
        }
      }
      .onChange(of: manager.messages.last?.text.count) { _, _ in
        if let id = manager.messages.last?.id {
          proxy.scrollTo(id, anchor: .bottom)
        }
      }
    }
  }

  private var emptyStateView: some View {
    let modelOpt = manager.selectedModelOption(for: manager.selectedProvider)
    return VStack(alignment: .leading, spacing: 12) {
      VStack(alignment: .leading, spacing: 4) {
        Text("Direct your edit with \(modelOpt.label)")
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(MacTheme.textPrimary)
        Text("Runs locally on your Mac using your own \(manager.selectedProvider.displayName) account — edits apply straight to your timeline with ⌘Z Undo.")
          .font(.system(size: 11))
          .foregroundStyle(MacTheme.textSecondary)
          .fixedSize(horizontal: false, vertical: true)
      }

      if !LocalAIConsent.shared.granted && manager.pendingConsent == nil {
        Button {
          manager.reviewConsent()
        } label: {
          HStack(spacing: 6) {
            Image(systemName: "hand.raised")
              .font(.system(size: 10.5, weight: .semibold))
            Text("AI Edit asks your OK once before it starts")
              .font(.system(size: 10.5, weight: .medium))
            Spacer(minLength: 4)
            Text("Review")
              .font(.system(size: 10.5, weight: .semibold))
          }
          .foregroundStyle(MacTheme.accent)
          .padding(.horizontal, 9)
          .padding(.vertical, 6)
          .background(MacTheme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
          .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(MacTheme.accent.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("mac.editPilotReviewConsent")
      }

      LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
        ForEach(Self.quickPrompts, id: \.label) { chip in
          Button {
            if model.store.needsAIPreparation && !analysis.isPreparing(model.store) && !skippedPreparePrompt {
              pendingPromptForPrepare = chip.prompt
            } else {
              manager.send(chip.prompt)
            }
          } label: {
            HStack(spacing: 6) {
              Image(systemName: chip.icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(MacTheme.accent)
              Text(chip.label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(MacTheme.textPrimary)
                .lineLimit(1)
              Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
          }
          .buttonStyle(.plain)
        }
      }
    }
    .padding(.top, 4)
  }

  @ViewBuilder
  private func messageBubble(_ msg: LocalAIChatMessage) -> some View {
    if msg.role == .user {
      HStack {
        Spacer(minLength: 28)
        VStack(alignment: .trailing, spacing: 4) {
          if let n = msg.attachmentCount, n > 0 {
            Label("\(n) picture\(n == 1 ? "" : "s")", systemImage: "photo")
              .font(.system(size: 10, weight: .medium))
              .foregroundStyle(MacTheme.textSecondary)
          }
          Text(msg.text)
            .font(.system(size: 12))
            .foregroundStyle(MacTheme.textPrimary)
            .textSelection(.enabled)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(MacTheme.accent.opacity(0.20), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(MacTheme.accent.opacity(0.45), lineWidth: 1))
        }
      }
    } else {
      VStack(alignment: .leading, spacing: 7) {
        HStack(spacing: 5) {
          Circle().fill(msg.provider.accentColor).frame(width: 6, height: 6)
          Text(msg.provider.displayName)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(MacTheme.textMuted)
          Spacer()
          if msg.undoCount > 0 {
            let canUndo = manager.canUndoTurn(messageID: msg.id)
            Button {
              manager.undoTurn(messageID: msg.id)
            } label: {
              HStack(spacing: 4) {
                Image(systemName: msg.undone ? "checkmark" : "arrow.uturn.backward")
                  .font(.system(size: 9.5, weight: .semibold))
                Text(msg.undone ? "Undone" : "Undo turn")
                  .font(.system(size: 10, weight: .semibold))
              }
              .foregroundStyle(canUndo ? MacTheme.accent : MacTheme.textMuted)
              .padding(.horizontal, 7)
              .padding(.vertical, 3)
              .background(MacTheme.controlBg, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!canUndo)
            .help(canUndo ? "Undo edits made in this turn" : (msg.undone ? "Turn already undone" : "Newer timeline edits exist — use ⌘Z to step back"))
          }
          if !msg.undone, !manager.canUndoTurn(messageID: msg.id), manager.canRevert(messageID: msg.id) {
            Button {
              if !manager.revert(toBefore: msg.id) { revertRefused = true }
            } label: {
              HStack(spacing: 4) {
                Image(systemName: "arrow.counterclockwise")
                  .font(.system(size: 9.5, weight: .semibold))
                Text("Revert to before this")
                  .font(.system(size: 10, weight: .semibold))
              }
              .foregroundStyle(MacTheme.accent)
              .padding(.horizontal, 7)
              .padding(.vertical, 3)
              .background(MacTheme.controlBg, in: Capsule())
            }
            .buttonStyle(.plain)
            .help("Take the video back to how it was when this message was sent (undoes this turn and every edit after it)")
          }
        }

        if !msg.steps.isEmpty {
          let live = manager.working && msg.id == manager.messages.last?.id
          let expanded = live || msg.steps.count <= 3 || expandedSteps.contains(msg.id)
          VStack(alignment: .leading, spacing: 4) {
            if !expanded {
              stepsSummaryRow(msg)
            } else {
              ForEach(msg.steps) { step in stepRow(step) }
              if msg.steps.count > 3 && !live {
                Button {
                  expandedSteps.remove(msg.id)
                } label: {
                  Text("Show less")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(MacTheme.textMuted)
                }
                .buttonStyle(.plain)
              }
            }
          }
        }

        if !LocalAIConsent.shared.granted, msg.steps.contains(where: { $0.status == .failed && ($0.summary.hasPrefix("Not allowed yet") || $0.summary.hasPrefix("Frames not allowed")) }) {
          Button {
            manager.reviewConsent()
          } label: {
            HStack(spacing: 4) {
              Image(systemName: "hand.raised").font(.system(size: 9.5, weight: .semibold))
              Text("Allow AI Edit…").font(.system(size: 10.5, weight: .semibold))
            }
            .foregroundStyle(MacTheme.accent)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(MacTheme.accent.opacity(0.14), in: Capsule())
          }
          .buttonStyle(.plain)
        }

        if !msg.text.isEmpty {
          Text(msg.text)
            .font(.system(size: 12))
            .foregroundStyle(MacTheme.textPrimary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
        }

        if msg.id == watchItMessageID {
          Button {
            composerFocused = false
            desktop.watchItRequests += 1
          } label: {
            HStack(spacing: 5) {
              Image(systemName: "play.fill").font(.system(size: 10, weight: .bold))
              Text("Watch it").font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(MacTheme.accentForeground)
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 7))
          }
          .buttonStyle(.plain)
          .help("Play the edited video from the start, full screen (Esc to come back)")
          .accessibilityIdentifier("mac.editPilotWatchIt")
        }

        if msg.awaitingApply == true, !manager.working, !msg.text.isEmpty {
          HStack(spacing: 8) {
            Button {
              manager.applyPlan(messageID: msg.id)
            } label: {
              HStack(spacing: 4) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                Text("Apply").font(.system(size: 11, weight: .semibold))
              }
              .foregroundStyle(MacTheme.accentForeground)
              .padding(.horizontal, 12)
              .frame(height: 24)
              .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .help("Let it make these edits")
            Text("or reply to change the plan")
              .font(.system(size: 10.5))
              .foregroundStyle(MacTheme.textMuted)
          }
        }

        if let err = msg.errorText, !err.isEmpty {
          HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill")
              .font(.system(size: 11))
              .foregroundStyle(.orange)
            Text(err)
              .font(.system(size: 11))
              .foregroundStyle(.orange)
              .fixedSize(horizontal: false, vertical: true)
          }
          .padding(8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
        }
      }
      .padding(10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(MacTheme.controlBg.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }
  }

  /// The reply that shows Watch it: the newest one whose turn made an edit that still stands, once its turn has finished
  /// and while the video has clips. Only the newest, since the button plays the video as it is now.
  private var watchItMessageID: UUID? {
    guard !manager.working, model.hasClips else { return nil }
    guard let msg = manager.messages.last(where: { m in
      m.role != .user && m.steps.contains { $0.status == .succeeded && !LocalTimelineBridge.isLookOnlyTool($0.tool) }
    }) else { return nil }
    return msg.undone ? nil : msg.id
  }

  private func stepRow(_ step: LocalAIToolStep) -> some View {
    HStack(spacing: 6) {
      switch step.status {
      case .running:
        ProgressView().controlSize(.mini).tint(MacTheme.accent)
      case .succeeded:
        Image(systemName: "checkmark.circle.fill")
          .font(.system(size: 10.5))
          .foregroundStyle(Color(red: 0.25, green: 0.80, blue: 0.50))
      case .failed:
        Image(systemName: "exclamationmark.triangle.fill")
          .font(.system(size: 10.5))
          .foregroundStyle(.orange)
      }
      Text(step.summary)
        .font(.system(size: 10.5, weight: .medium))
        .foregroundStyle(MacTheme.textSecondary)
        .lineLimit(2)
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 5)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(MacTheme.windowBg.opacity(0.75), in: RoundedRectangle(cornerRadius: 6))
  }

  /// A finished turn's steps in one line: how many edits it made, how often it looked, what didn't work.
  private func stepsSummaryRow(_ msg: LocalAIChatMessage) -> some View {
    let edits = msg.steps.filter { $0.status == .succeeded && !LocalTimelineBridge.isLookOnlyTool($0.tool) }
    let looks = msg.steps.filter { $0.status == .succeeded && LocalTimelineBridge.isLookOnlyTool($0.tool) }.count
    let failed = msg.steps.filter { $0.status == .failed }.count
    var parts: [String] = []
    if !edits.isEmpty { parts.append("\(edits.count) edit\(edits.count == 1 ? "" : "s")") }
    if looks > 0 { parts.append("looked \(looks) time\(looks == 1 ? "" : "s")") }
    if failed > 0 { parts.append("\(failed) didn't work") }
    let detail = edits.prefix(3).map(\.summary).joined(separator: " · ")
    return Button {
      expandedSteps.insert(msg.id)
    } label: {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 6) {
          Image(systemName: failed > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(.system(size: 10.5))
            .foregroundStyle(failed > 0 ? Color.orange : Color(red: 0.25, green: 0.80, blue: 0.50))
          Text(parts.isEmpty ? "\(msg.steps.count) steps" : parts.joined(separator: " · "))
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)
          Spacer(minLength: 4)
          Text("Show all \(msg.steps.count)")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(MacTheme.accent)
          Image(systemName: "chevron.down")
            .font(.system(size: 8.5, weight: .bold))
            .foregroundStyle(MacTheme.accent)
        }
        if !detail.isEmpty {
          Text(detail)
            .font(.system(size: 10))
            .foregroundStyle(MacTheme.textMuted)
            .lineLimit(2)
        }
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(MacTheme.windowBg.opacity(0.75), in: RoundedRectangle(cornerRadius: 6))
    }
    .buttonStyle(.plain)
  }

  // MARK: - Inline Provider Setup Card

  private func providerSetupCard(for id: LocalAIProviderID, status: LocalAIProviderStatus) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        ZStack {
          RoundedRectangle(cornerRadius: 8)
            .fill(id.accentColor.opacity(0.20))
            .frame(width: 34, height: 34)
          LocalAIProviderIcon(provider: id, size: 17)
        }
        VStack(alignment: .leading, spacing: 2) {
          Text("Connect \(id.displayName)")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
          Text(id.subtitle)
            .font(.system(size: 10.5))
            .foregroundStyle(MacTheme.textSecondary)
        }
        Spacer()
        Button("Providers") {
          openConnections(for: id, tab: .providers)
        }
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(MacTheme.accent)
        .buttonStyle(.plain)
      }

      Text(id.signInHint)
        .font(.system(size: 11))
        .foregroundStyle(MacTheme.textSecondary)
        .fixedSize(horizontal: false, vertical: true)

      // Step 1: Install CLI
      VStack(alignment: .leading, spacing: 6) {
        let cliTitle = id.cliDisplayLabel(binaryName: status.binaryName)
        HStack(spacing: 8) {
          Image(systemName: status.installed ? "checkmark.circle.fill" : "1.circle.fill")
            .foregroundStyle(status.installed ? Color(red: 0.25, green: 0.80, blue: 0.50) : MacTheme.accent)
          Text(status.installed ? "\(cliTitle) installed" : "Install \(cliTitle) on this Mac")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
          Spacer()
          if !status.installed {
            Link(destination: id.installURL) {
              HStack(spacing: 4) {
                Text("Install Guide")
                  .font(.system(size: 11, weight: .semibold))
                Image(systemName: "arrow.up.right")
                  .font(.system(size: 9.5, weight: .semibold))
              }
              .foregroundStyle(MacTheme.accentForeground)
              .padding(.horizontal, 10)
              .frame(height: 24)
              .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 6))
            }
          }
        }
        if status.installed && !status.version.isEmpty {
          Text(status.version)
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(MacTheme.textMuted)
            .padding(.leading, 24)
        }
      }
      .padding(10)
      .background(MacTheme.windowBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))

      // Step 2: Sign in with subscription
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          Image(systemName: status.signedIn ? "checkmark.circle.fill" : "2.circle.fill")
            .foregroundStyle(status.signedIn ? Color(red: 0.25, green: 0.80, blue: 0.50) : (status.installed ? MacTheme.accent : MacTheme.textMuted))
          Text(status.signedIn ? "Signed in (\(status.authSummary))" : "Sign in with your \(id.displayName) account")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(status.installed ? MacTheme.textPrimary : MacTheme.textMuted)
          Spacer()
          if status.installed && !status.signedIn {
            Button {
              manager.signIn(id)
            } label: {
              HStack(spacing: 5) {
                if manager.signingInProvider == id {
                  ProgressView().controlSize(.mini).tint(MacTheme.accentForeground)
                }
                Text(manager.signingInProvider == id ? "Signing in…" : "Sign in")
                  .font(.system(size: 11, weight: .semibold))
              }
              .foregroundStyle(MacTheme.accentForeground)
              .padding(.horizontal, 10)
              .frame(height: 24)
              .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .disabled(manager.isSettingUp)
          }
        }

        if status.installed && !status.signedIn {
          Button {
            withAnimation(.easeInOut(duration: 0.15)) { showAPIKeyField.toggle() }
          } label: {
            HStack(spacing: 4) {
              Image(systemName: showAPIKeyField ? "chevron.down" : "chevron.right")
                .font(.system(size: 9, weight: .bold))
              Text("Or connect with an API key (saved in macOS Keychain)")
                .font(.system(size: 10.5))
            }
            .foregroundStyle(MacTheme.textMuted)
          }
          .buttonStyle(.plain)
          .padding(.leading, 24)

          if showAPIKeyField {
            HStack(spacing: 6) {
              SecureField(id.apiKeyPlaceholder, text: $apiKeyInput)
                .textFieldStyle(.plain)
                .font(.system(size: 11, design: .monospaced))
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
              Button("Save") {
                let trimmed = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                apiKeyInput = ""
                showAPIKeyField = false
                manager.signIn(id, apiKey: trimmed)
              }
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(MacTheme.textPrimary)
              .padding(.horizontal, 10)
              .frame(height: 26)
              .background(MacTheme.buttonBg, in: RoundedRectangle(cornerRadius: 5))
              .buttonStyle(.plain)
            }
            .padding(.leading, 24)
          }
        }
      }
      .padding(10)
      .background(MacTheme.windowBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))

      if !status.binaryError.isEmpty {
        Text(status.binaryError)
          .font(.system(size: 11))
          .foregroundStyle(.orange)
          .fixedSize(horizontal: false, vertical: true)
          .padding(8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
      }

      LocalAISignInCodeBox(
        manager: manager,
        provider: id,
        compact: true,
        autoFocus: connectionsTarget == nil
      )

      if manager.setupOwnerProvider == id, let err = manager.setupError, !err.isEmpty {
        Text(err)
          .font(.system(size: 11))
          .foregroundStyle(.orange)
          .fixedSize(horizontal: false, vertical: true)
          .padding(8)
          .frame(maxWidth: .infinity, alignment: .leading)
          .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
      }

      if manager.setupOwnerProvider == id && !manager.setupLog.isEmpty {
        Button {
          showLogDetails.toggle()
        } label: {
          HStack(spacing: 4) {
            Image(systemName: showLogDetails ? "chevron.down" : "chevron.right")
              .font(.system(size: 9, weight: .bold))
            Text(showLogDetails ? "Hide setup output" : "Show setup output (\(manager.setupLog.count) lines)")
              .font(.system(size: 10.5))
          }
          .foregroundStyle(MacTheme.textMuted)
        }
        .buttonStyle(.plain)

        if showLogDetails {
          ScrollView {
            Text(manager.setupLog.joined(separator: "\n"))
              .font(.system(size: 10, design: .monospaced))
              .foregroundStyle(MacTheme.textSecondary)
              .frame(maxWidth: .infinity, alignment: .leading)
              .textSelection(.enabled)
          }
          .frame(maxHeight: 110)
          .padding(8)
          .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 6))
        }
      }

      HStack(spacing: 8) {
        Button {
          manager.refreshProviders()
        } label: {
          HStack(spacing: 4) {
            Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold))
            Text(manager.detecting ? "Checking…" : "Already set up? Re-check")
              .font(.system(size: 10.5, weight: .medium))
          }
          .foregroundStyle(MacTheme.textSecondary)
        }
        .buttonStyle(.plain)
        Spacer()
      }
    }
    .padding(12)
    .background(MacTheme.controlBg.opacity(0.42), in: RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
  }

  // MARK: - One-Time Local AI Consent Banner

  private func consentBanner(pending: LocalAIManager.PendingConsent) -> some View {
    let title = "Let AI Edit work with \(pending.provider.displayName)?"
    let bodyText = LocalAIConsent.approvedProviderNoticeBody(providerName: pending.provider.displayName)
    return VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Image(systemName: "hand.raised.fill")
          .font(.system(size: 12))
          .foregroundStyle(MacTheme.accent)
        Text(title)
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(MacTheme.textPrimary)
      }
      Text(bodyText)
        .font(.system(size: 10.5))
        .foregroundStyle(MacTheme.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 8) {
        Button {
          manager.confirmConsentAndSend()
        } label: {
          Text(pending.prompt.isEmpty ? "Allow" : "Allow & Send")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MacTheme.accentForeground)
            .padding(.horizontal, 12)
            .frame(height: 24)
            .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        Button("Not now") {
          manager.cancelConsent()
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(MacTheme.textSecondary)
        .buttonStyle(.plain)
      }
    }
    .padding(12)
    .background(MacTheme.accent.opacity(0.10))
    .overlay(alignment: .bottom) { Rectangle().fill(MacTheme.accent.opacity(0.3)).frame(height: 1) }
  }

  private var pluginUnavailableCard: some View {
    VStack(spacing: 10) {
      Spacer()
      Image(systemName: "desktopcomputer")
        .font(.system(size: 24))
        .foregroundStyle(MacTheme.textMuted)
      Text("Local AI tools run on the Mac")
        .font(.system(size: 12.5, weight: .semibold))
        .foregroundStyle(MacTheme.textPrimary)
      Text("AI Edit runs Claude, ChatGPT, Grok or Gemini through their command-line tools, which need the Mac app’s local AI plug-in.")
        .font(.system(size: 11))
        .foregroundStyle(MacTheme.textSecondary)
        .multilineTextAlignment(.center)
      Spacer()
    }
    .padding(20)
  }

  // MARK: - Composer & Unified Model + Effort Selector Row

  private var composerArea: some View {
    let activeModel = manager.selectedModelOption(for: manager.selectedProvider)
    let suggestions = currentSuggestions
    return VStack(spacing: 8) {
      queuedChips
      selectedTargetChip
      attachmentChips
      if !suggestions.isEmpty {
        suggestionList(suggestions)
      }

      HStack(alignment: .bottom, spacing: 6) {
        Menu {
          Button {
            Task { @MainActor in
              if let frameImg = await model.frame(atTimeline: model.time) {
                manager.addAttachment(frameImg)
              }
            }
          } label: {
            Label("Attach Current Video Frame", systemImage: "viewfinder")
          }
          .disabled(!model.hasClips)
          Button {
            attachingImageFile = true
          } label: {
            Label("Attach Image from Files…", systemImage: "photo.badge.plus")
          }
        } label: {
          Image(systemName: "plus")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)
            .frame(width: 28, height: 30)
            .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 8))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .disabled(!manager.activeStatus.ready)
        .help("Attach current video frame or an image from Files")
        .accessibilityLabel("Attach picture")
        .accessibilityIdentifier("mac.editPilotAttachButton")

        EditPilotComposer(
          text: $draft,
          focused: $composerFocused,
          placeholder: composerPlaceholder(modelLabel: activeModel.label),
          enabled: manager.activeStatus.ready,
          onSubmit: { submitDraft() },
          onStop: { manager.stop() },
          recall: { manager.lastUserText },
          suggesting: !suggestions.isEmpty,
          onSuggestionKey: { key in handleSuggestionKey(key, suggestions) },
          onPasteImages: { images in images.forEach { manager.addAttachment($0) } }
        )
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(composerFocused ? MacTheme.accent.opacity(0.6) : MacTheme.subtleLine, lineWidth: 1))

        ChatDictationButton(recorder: dictation, style: .editPilot, disabled: !manager.activeStatus.ready) { spoken in
          draft = ChatDictation.append(spoken, to: draft)
          composerFocused = true
        }

        if manager.working {
          Button {
            manager.stop()
          } label: {
            Image(systemName: "stop.fill")
              .font(.system(size: 11, weight: .bold))
              .foregroundStyle(.white)
              .frame(width: 30, height: 30)
              .background(Color.red.opacity(0.85), in: RoundedRectangle(cornerRadius: 8))
          }
          .buttonStyle(.plain)
          .help("Stop (⌘.)")
          .accessibilityLabel("Stop")
        }
        if !manager.working || canSend {
          Button {
            submitDraft()
          } label: {
            Image(systemName: manager.working ? "text.append" : "arrow.up")
              .font(.system(size: 12, weight: .bold))
              .foregroundStyle(canSend ? MacTheme.accentForeground : MacTheme.textMuted)
              .frame(width: 30, height: 30)
              .background(canSend ? MacTheme.accent : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 8))
          }
          .buttonStyle(.plain)
          .disabled(!canSend)
          .help(manager.working ? "Send when this turn finishes (Return)" : "Send to \(activeModel.label) (Return · Shift-Return for a new line)")
          .accessibilityLabel(manager.working ? "Queue message" : "Send")
        }
      }

      ChatDictationNotice(recorder: dictation)

      // Unified Model Picker Pill + Effort Pill + Connection Status
      HStack(spacing: 6) {
        unifiedModelPickerPill
        MacEditPilotEffortPicker(manager: manager)
        askFirstPill
        Spacer(minLength: 4)
        statusBadge
      }
    }
    .padding(10)
    .background(MacTheme.headerBg.opacity(0.75))
  }

  // MARK: - Ask Before Editing, Pictures, @ Mentions and / Commands

  private var askFirstPill: some View {
    Button {
      manager.askBeforeEditing.toggle()
    } label: {
      HStack(spacing: 4) {
        Image(systemName: manager.askBeforeEditing ? "hand.raised.fill" : "hand.raised")
          .font(.system(size: 9.5, weight: .semibold))
        Text("Ask first")
          .font(.system(size: 10.5, weight: .semibold))
      }
      .foregroundStyle(manager.askBeforeEditing ? MacTheme.accent : MacTheme.textMuted)
      .padding(.horizontal, 8)
      .frame(height: 24)
      .background(manager.askBeforeEditing ? MacTheme.accent.opacity(0.15) : MacTheme.controlBg, in: Capsule())
      .overlay(Capsule().strokeBorder(manager.askBeforeEditing ? MacTheme.accent.opacity(0.5) : MacTheme.subtleLine, lineWidth: 1))
    }
    .buttonStyle(.plain)
    .help(manager.askBeforeEditing
          ? "Ask before editing is on: it replies with a plan, and you press Apply to let it edit"
          : "Ask before editing: get a plan to approve before anything changes")
    .accessibilityIdentifier("mac.editPilotAskFirst")
  }

  @ViewBuilder
  private var attachmentChips: some View {
    if !manager.attachments.isEmpty {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 6) {
          ForEach(manager.attachments) { item in
            ZStack(alignment: .topTrailing) {
              // (an attachment may still be waiting for its picture: an empty tile until it comes)
              Image(uiImage: (item.thumbnail as UIImage?) ?? UIImage())
                .resizable()
                .scaledToFill()
                .frame(width: 44, height: 44)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
              Button {
                manager.removeAttachment(item.id)
              } label: {
                Image(systemName: "xmark.circle.fill")
                  .font(.system(size: 12))
                  .foregroundStyle(.white, Color.black.opacity(0.7))
              }
              .buttonStyle(.plain)
              .offset(x: 4, y: -4)
              .help("Remove picture")
            }
          }
          Text("Sent with your next message")
            .font(.system(size: 9.5))
            .foregroundStyle(MacTheme.textMuted)
        }
        .padding(.top, 4)
        .padding(.trailing, 4)
      }
    }
  }

  /// One line of the @ or / list.
  struct Suggestion: Identifiable, Equatable {
    enum Kind: Equatable { case mention(context: String), prompt(String), newChat, toggleAskFirst }
    let id: String
    let icon: String
    let title: String
    let detail: String
    let kind: Kind
  }

  private static let slashCommands: [(name: String, prompt: String)] = [
    ("silences", "Remove silences and long pauses over 0.5s across the timeline to tighten the pacing."),
    ("captions", "Generate clean on-device captions for this video with keyword highlights."),
    ("duck", "Auto-duck the background music tracks smoothly underneath speech."),
    ("title", "Add a bold opening title at the current playhead that fits this video."),
    ("color", "Give the clips a clean, balanced cinematic color polish with subtle contrast and warmth."),
    ("transitions", "Add short cross-dissolve transitions between cuts.")
  ]

  /// What can be named with @: the playhead's frame, each clip, overlay, text, sound and marker.
  private var mentionCandidates: [Suggestion] {
    let cut = model.cut
    var out: [Suggestion] = []
    let t = model.time
    out.append(Suggestion(id: "@Frame", icon: "viewfinder", title: "Frame \(Self.formatTime(t))", detail: "The picture at the playhead",
                          kind: .mention(context: "the whole picture at \(String(format: "%.2f", t))s on the timeline (look with render_preview or get_frames at that time)")))
    let starts = cut.starts
    for i in cut.pieces.indices where !cut.pieces[i].isGap {
      let p = cut.pieces[i]
      let name = (p.photo && p.clip.hasPrefix("freeze-")) ? "Freeze" : (model.store.clips.first(where: { $0.id == p.clip })?.file.lastPathComponent ?? "clip")
      let span = "\(Self.formatTime(starts[i]))–\(Self.formatTime(starts[i] + p.length))"
      out.append(Suggestion(id: "@Clip \(i + 1)", icon: p.photo ? "photo" : "film", title: "Clip \(i + 1)", detail: "\(name) · \(span)",
                            kind: .mention(context: "main clip index \(i) on V1 (\"\(name)\", \(span))")))
    }
    for j in cut.clipOverlays.indices {
      let ov = cut.clipOverlays[j]
      let span = "\(Self.formatTime(ov.from))–\(Self.formatTime(ov.to))"
      out.append(Suggestion(id: "@Overlay \(j + 1)", icon: ov.photo ? "photo.on.rectangle" : "square.on.square", title: "Overlay \(j + 1)", detail: span,
                            kind: .mention(context: "overlay index \(j) (\(span))")))
    }
    for k in cut.texts.indices {
      let words = String(cut.texts[k].lines.joined(separator: " ").prefix(28))
      out.append(Suggestion(id: "@Text \(k + 1)", icon: "textformat", title: "Text \(k + 1)", detail: "“\(words)”",
                            kind: .mention(context: "text index \(k) (\"\(words)\")")))
    }
    for a in cut.tracks.indices {
      let title = cut.tracks[a].title ?? cut.tracks[a].clip
      out.append(Suggestion(id: "@Audio \(a + 1)", icon: "waveform", title: "Audio \(a + 1)", detail: title,
                            kind: .mention(context: "audio track index \(a) (\"\(title)\")")))
    }
    for (m, marker) in desktop.markers.enumerated() {
      out.append(Suggestion(id: "@Marker \(m + 1)", icon: "bookmark", title: "Marker \(m + 1)", detail: Self.formatTime(marker.time),
                            kind: .mention(context: "marker \(m + 1) at \(String(format: "%.2f", marker.time))s")))
    }
    return out
  }

  /// The list to show for what's being typed: / at the start for commands, @ in the last word for things to name.
  private var currentSuggestions: [Suggestion] {
    guard composerFocused, draft != suggestionsDismissedFor else { return [] }
    if draft.hasPrefix("/"), !draft.contains(" "), !draft.contains("\n") {
      let q = draft.dropFirst().lowercased()
      var all = Self.slashCommands.map { cmd in
        Suggestion(id: "/\(cmd.name)", icon: "command", title: "/\(cmd.name)", detail: cmd.prompt, kind: .prompt(cmd.prompt))
      }
      all.append(Suggestion(id: "/new", icon: "square.and.pencil", title: "/new", detail: "Start a new chat", kind: .newChat))
      all.append(Suggestion(id: "/askfirst", icon: "hand.raised", title: "/askfirst",
                            detail: manager.askBeforeEditing ? "Turn ask-before-editing off" : "Ask before editing: get a plan first", kind: .toggleAskFirst))
      return Array(all.filter { q.isEmpty || $0.title.dropFirst().lowercased().hasPrefix(q) }.prefix(8))
    }
    guard let token = trailingMentionQuery else { return [] }
    let q = token.lowercased()
    return Array(mentionCandidates.filter { q.isEmpty || $0.title.lowercased().contains(q) || $0.detail.lowercased().contains(q) }.prefix(8))
  }

  /// The text after an @ that starts the last word being typed ("@cl" → "cl"), or nil.
  private var trailingMentionQuery: String? {
    guard let at = draft.lastIndex(of: "@") else { return nil }
    if at != draft.startIndex {
      let before = draft[draft.index(before: at)]
      guard before == " " || before == "\n" else { return nil }
    }
    let rest = draft[draft.index(after: at)...]
    guard rest.count <= 24, !rest.contains("\n"), rest.filter({ $0 == " " }).count <= 1 else { return nil }
    return String(rest)
  }

  private func suggestionList(_ items: [Suggestion]) -> some View {
    let selected = min(max(0, suggestionIndex), items.count - 1)
    return VStack(spacing: 1) {
      ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
        Button {
          pick(item)
        } label: {
          HStack(spacing: 8) {
            Image(systemName: item.icon)
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(MacTheme.accent)
              .frame(width: 16)
            Text(item.title)
              .font(.system(size: 11.5, weight: .semibold))
              .foregroundStyle(MacTheme.textPrimary)
            Text(item.detail)
              .font(.system(size: 10.5))
              .foregroundStyle(MacTheme.textMuted)
              .lineLimit(1)
              .truncationMode(.tail)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 8)
          .padding(.vertical, 5)
          .background(i == selected ? MacTheme.accent.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 5))
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }
    }
    .padding(4)
    .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 8))
    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
    .onChange(of: items.map(\.id)) { _, _ in suggestionIndex = 0 }
  }

  private func handleSuggestionKey(_ key: EditPilotSuggestionKey, _ items: [Suggestion]) {
    guard !items.isEmpty else { return }
    switch key {
    case .up: suggestionIndex = (suggestionIndex - 1 + items.count) % items.count
    case .down: suggestionIndex = (suggestionIndex + 1) % items.count
    case .pick: pick(items[min(max(0, suggestionIndex), items.count - 1)])
    case .dismiss: suggestionsDismissedFor = draft
    }
  }

  private func pick(_ item: Suggestion) {
    suggestionIndex = 0
    switch item.kind {
    case .prompt(let text):
      draft = text
    case .newChat:
      draft = ""
      manager.newConversation()
    case .toggleAskFirst:
      draft = ""
      manager.askBeforeEditing.toggle()
    case .mention:
      if let at = draft.lastIndex(of: "@") {
        draft = String(draft[..<at]) + item.id + " "
      }
    }
    composerFocused = true
  }

  /// "[@Clip 3 = main clip index 2 on V1 (…)]" for each thing named in the message, so the AI knows exactly which.
  private func mentionContext(for text: String) -> String {
    guard text.contains("@") else { return "" }
    let lines = mentionCandidates.compactMap { item -> String? in
      guard case .mention(let context) = item.kind else { return nil }
      let token = item.id
      guard let range = text.range(of: token) else { return nil }
      // "@Clip 1" mustn't match inside "@Clip 12"
      if range.upperBound < text.endIndex, text[range.upperBound].isNumber { return nil }
      return "[\(token) = \(context)]"
    }
    return lines.isEmpty ? "" : "\n\n" + lines.joined(separator: "\n")
  }

  private var unifiedModelPickerPill: some View {
    let provider = manager.selectedProvider
    let modelOpt = manager.selectedModelOption(for: provider)
    let st = manager.activeStatus
    return Button {
      showModelPicker.toggle()
    } label: {
      HStack(spacing: 5) {
        ZStack {
          LocalAIProviderIcon(provider: provider, size: 12)
          Circle()
            .fill(st.ready ? Color(red: 0.25, green: 0.80, blue: 0.50) : Color.orange)
            .frame(width: 5, height: 5)
            .offset(x: 6, y: 5)
        }
        .frame(width: 15, height: 15)

        Text(modelOpt.label)
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(MacTheme.textPrimary)
          .lineLimit(1)

        Image(systemName: "chevron.up.chevron.down")
          .font(.system(size: 8.5, weight: .semibold))
          .foregroundStyle(MacTheme.textMuted)
      }
      .padding(.horizontal, 9)
      .frame(height: 24)
      .background(MacTheme.controlBg, in: Capsule())
      .overlay(Capsule().strokeBorder(showModelPicker ? MacTheme.accent.opacity(0.65) : MacTheme.subtleLine, lineWidth: 1))
    }
    .buttonStyle(.plain)
    .popover(isPresented: $showModelPicker, arrowEdge: .top) {
      MacEditPilotModelPickerPopover(
        manager: manager,
        onOpenConnections: { pid in openConnections(for: pid) },
        onDismiss: { showModelPicker = false }
      )
    }
    .accessibilityIdentifier("mac.editPilotProviderPicker")
    .help("Switch provider or model")
  }

  private var statusBadge: some View {
    let st = manager.activeStatus
    let label: String
    if manager.discoveringModels.contains(manager.selectedProvider) {
      label = "Syncing models…"
    } else if st.ready {
      label = st.authSummary.isEmpty ? "Ready" : st.authSummary
    } else if st.installed {
      label = "Sign in needed"
    } else {
      label = "Not installed"
    }
    return Text(label)
      .font(.system(size: 9.5, weight: .medium))
      .foregroundStyle(MacTheme.textMuted)
      .lineLimit(1)
  }

  private struct SelectedTargetSummary {
    let icon: String
    let label: String
    let promptContext: String
    let supportsCrop: Bool
  }

  private var activeSelectedTarget: SelectedTargetSummary? {
    let cut = model.cut
    if let j = model.selectedClipOverlay, cut.clipOverlays.indices.contains(j) {
      let ov = cut.clipOverlays[j]
      let rows = cut.clipOverlayRows
      let vTrack = "V\((rows.indices.contains(j) ? rows[j] : 0) + 2)"
      let name = (ov.photo && ov.clip.hasPrefix("freeze-"))
        ? "Freeze"
        : (model.store.clips.first(where: { $0.id == ov.clip })?.file.lastPathComponent ?? "Overlay \(j + 1)")
      let span = "\(Self.formatTime(ov.from))–\(Self.formatTime(ov.to))"
      return SelectedTargetSummary(
        icon: ov.photo ? "photo.on.rectangle" : "square.on.square",
        label: "\(vTrack) · \(name) (\(span))",
        promptContext: "[Selected target: overlay index \(j) on \(vTrack) (\"\(name)\", \(span))]",
        supportsCrop: true
      )
    }
    if let i = model.selected, cut.pieces.indices.contains(i), !cut.pieces[i].isGap {
      let p = cut.pieces[i]
      let st = cut.starts[i]
      let name = (p.photo && p.clip.hasPrefix("freeze-"))
        ? "Freeze"
        : (model.store.clips.first(where: { $0.id == p.clip })?.file.lastPathComponent ?? "Clip \(i + 1)")
      let span = "\(Self.formatTime(st))–\(Self.formatTime(st + p.length))"
      return SelectedTargetSummary(
        icon: p.photo ? "photo" : "film",
        label: "V1 · \(name) (\(span))",
        promptContext: "[Selected target: main clip index \(i) on V1 (\"\(name)\", \(span))]",
        supportsCrop: true
      )
    }
    if let t = model.selectedText, cut.texts.indices.contains(t) {
      let preview = String(cut.texts[t].lines.joined(separator: " ").prefix(22))
      return SelectedTargetSummary(
        icon: "textformat",
        label: "Text · “\(preview)”",
        promptContext: "[Selected target: text index \(t) (\"\(preview)\")]",
        supportsCrop: false
      )
    }
    if let a = model.selectedTrack, cut.tracks.indices.contains(a) {
      let title = cut.tracks[a].title ?? cut.tracks[a].clip
      return SelectedTargetSummary(
        icon: "waveform",
        label: "Audio · \(title)",
        promptContext: "[Selected target: audio track index \(a) (\"\(title)\")]",
        supportsCrop: false
      )
    }
    return nil
  }

  @ViewBuilder
  private var selectedTargetChip: some View {
    if let target = activeSelectedTarget {
      HStack(spacing: 6) {
        Image(systemName: target.icon)
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(MacTheme.accent)
        Text(target.label)
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(MacTheme.textPrimary)
          .lineLimit(1)
          .truncationMode(.middle)
        Spacer(minLength: 4)
        if target.supportsCrop, let openCrop = model.onRequestDesktopCrop {
          Button(action: openCrop) {
            HStack(spacing: 3) {
              Image(systemName: "crop").font(.system(size: 9.5, weight: .semibold))
              Text("Crop…").font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(MacTheme.accent)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(MacTheme.accent.opacity(0.15), in: Capsule())
          }
          .buttonStyle(.plain)
          .help("Open interactive freeform Crop for this selection")
        }
        Button {
          model.selectNothing()
        } label: {
          Image(systemName: "xmark")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(MacTheme.textMuted)
            .frame(width: 16, height: 16)
        }
        .buttonStyle(.plain)
        .help("Clear target selection")
      }
      .padding(.horizontal, 9)
      .padding(.vertical, 5)
      .background(MacTheme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
      .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(MacTheme.accent.opacity(0.35), lineWidth: 1))
    }
  }

  private func composerPlaceholder(modelLabel: String) -> String {
    if activeSelectedTarget != nil {
      return "Ask \(modelLabel) to edit or crop the selected item…"
    }
    return "Ask \(modelLabel) to edit your timeline…"
  }

  private var canSend: Bool {
    manager.activeStatus.ready && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

  private func submitDraft() {
    guard canSend else { return }
    let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    let text = typed + mentionContext(for: typed)
    draft = ""
    suggestionsDismissedFor = nil
    if model.store.needsAIPreparation && !analysis.isPreparing(model.store) && !skippedPreparePrompt {
      pendingPromptForPrepare = text
      return
    }
    dispatchPreparedPrompt(text)
  }

  private func dispatchPreparedPrompt(_ text: String) {
    // LocalTimelineBridge.buildSystemPrompt automatically includes the active timeline selection (piece/overlay/text/track)
    if manager.working {
      manager.enqueue(text)
    } else {
      manager.send(text)
    }
    composerFocused = true
  }

  @ViewBuilder
  private var prepareForAIBanner: some View {
    let total = model.store.aiPreparableClips.count
    let ready = model.store.aiReadyClipCount
    let unprepared = model.store.aiUnpreparedClipCount
    let running = analysis.isPreparing(model.store)
    if running || unprepared > 0 {
      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 7) {
          if running {
            ProgressView().controlSize(.mini).tint(MacTheme.accent)
          } else {
            Image(systemName: "waveform.and.magnifyingglass")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(MacTheme.accent)
          }
          VStack(alignment: .leading, spacing: 1) {
            Text(running
              ? "Preparing for AI · \(ready) of \(total)"
              : "Prepare \(unprepared) \(unprepared == 1 ? "clip" : "clips") for AI")
              .font(.system(size: 11, weight: .semibold).monospacedDigit())
              .foregroundStyle(MacTheme.textPrimary)
              .lineLimit(1)
            Text(running
              ? "Reading speech, faces & labels on this Mac"
              : "Transcribes speech & scans scenes once, on this Mac")
              .font(.system(size: 10))
              .foregroundStyle(MacTheme.textSecondary)
              .lineLimit(1)
          }
          Spacer(minLength: 4)
          if running {
            Button("Stop") {
              analysis.cancelPreparation(for: model.store)
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 5))
            .buttonStyle(.plain)
            .accessibilityIdentifier("mac.editPilot.prepareStop")
          } else {
            Button("Prepare") {
              analysis.prepareForAI(model.store)
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(MacTheme.accentForeground)
            .padding(.horizontal, 9).padding(.vertical, 3)
            .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
            .buttonStyle(.plain)
            .accessibilityIdentifier("mac.editPilot.prepare")
          }
        }
        if running && total > 0 {
          let frac = min(1, max(0, Double(ready) / Double(total)))
          GeometryReader { bar in
            ZStack(alignment: .leading) {
              Capsule().fill(Color.white.opacity(0.10))
              Capsule().fill(MacTheme.accent).frame(width: min(bar.size.width, max(4, bar.size.width * CGFloat(frac))))
            }
          }
          .frame(height: 2.5)
        }
      }
      .padding(.horizontal, 10)
      .padding(.vertical, 7)
      .background(MacTheme.accent.opacity(0.08))
      Rectangle().fill(MacTheme.subtleLine).frame(height: 1)
    }
  }

  /// Messages typed while a turn runs: each waits here and goes when the turn finishes (after a Stop, press its arrow).
  @ViewBuilder
  private var queuedChips: some View {
    if !manager.queued.isEmpty {
      VStack(spacing: 4) {
        ForEach(manager.queued) { item in
          HStack(spacing: 6) {
            Image(systemName: "clock")
              .font(.system(size: 9.5, weight: .semibold))
              .foregroundStyle(MacTheme.textMuted)
            Text(item.text)
              .font(.system(size: 10.5))
              .foregroundStyle(MacTheme.textSecondary)
              .lineLimit(1)
              .truncationMode(.tail)
            Spacer(minLength: 4)
            if !manager.working && item.id == manager.queued.first?.id {
              Button {
                manager.sendNextQueued()
              } label: {
                Image(systemName: "arrow.up")
                  .font(.system(size: 9, weight: .bold))
                  .foregroundStyle(MacTheme.accent)
                  .frame(width: 16, height: 16)
              }
              .buttonStyle(.plain)
              .help("Send now")
            }
            Button {
              manager.removeQueued(item.id)
            } label: {
              Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(MacTheme.textMuted)
                .frame(width: 16, height: 16)
            }
            .buttonStyle(.plain)
            .help("Don't send")
          }
          .padding(.horizontal, 9)
          .padding(.vertical, 4)
          .background(MacTheme.controlBg.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
        }
      }
    }
  }

  fileprivate static func formatTime(_ seconds: Double) -> String {
    let clamped = max(0, seconds)
    let mins = Int(clamped) / 60
    let secs = clamped - Double(mins * 60)
    return String(format: "%d:%04.1f", mins, secs)
  }
}

/// Isolated playhead-reading leaf view for the Edit Pilot live context bar so 60Hz `model.time` updates never
/// invalidate the surrounding chat list or TextKit composer in `MacEditPilotPanel`.
private struct MacEditPilotLiveContextStrip: View {
  let model: TimelineEditorModel
  let desktop: MacEditorState
  var onOpenMCP: (() -> Void)? = nil

  private var summary: String {
    var parts: [String] = [MacEditPilotPanel.formatTime(model.time)]
    if let range = desktop.effectiveRange(duration: model.cut.videoLength) {
      parts.append("Range \(MacEditPilotPanel.formatTime(range.lo))–\(MacEditPilotPanel.formatTime(range.hi))")
    }
    if let i = model.selected, model.cut.pieces.indices.contains(i) {
      parts.append("Clip \(i + 1)")
    } else if let t = model.selectedText, model.cut.texts.indices.contains(t) {
      parts.append("Text \(t + 1)")
    } else if let a = model.selectedTrack, model.cut.tracks.indices.contains(a) {
      parts.append(model.cut.tracks[a].title ?? "Audio \(a + 1)")
    } else if let o = model.selectedClipOverlay, model.cut.clipOverlays.indices.contains(o) {
      parts.append("Overlay \(o + 1)")
    } else if model.selectedCaption != nil {
      parts.append("Caption")
    }
    return parts.joined(separator: " · ")
  }

  var body: some View {
    let localCount = LocalTimelineBridge.localToolCount
    return HStack(spacing: 6) {
      Image(systemName: "timeline.selection")
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(MacTheme.accent)
      Text(summary)
        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
        .foregroundStyle(MacTheme.textSecondary)
        .lineLimit(1)
        .truncationMode(.tail)
      Spacer(minLength: 4)
      Button {
        onOpenMCP?()
      } label: {
        HStack(spacing: 4) {
          Circle()
            .fill(Color(red: 0.25, green: 0.80, blue: 0.50))
            .frame(width: 5.5, height: 5.5)
          Text("\(localCount) local tools")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(MacTheme.textSecondary)
            .lineLimit(1)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(MacTheme.controlBg.opacity(0.8), in: Capsule())
      }
      .buttonStyle(.plain)
      .help("\(localCount) instant local Mac tools")
      .accessibilityIdentifier("mac.editPilotToolStatusPill")
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 5)
    .background(MacTheme.windowBg.opacity(0.65))
  }
}
