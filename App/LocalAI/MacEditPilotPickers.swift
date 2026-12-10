// Provider & Model Picker Popover, Reasoning Effort Pill, and "Connect AI Models" Settings Sheet
// for Mac Edit Pilot: live-discovered models per provider, Favorites, collapsible legacy models, custom model IDs,
// reasoning effort, and installing and signing in to each provider's CLI.
import SwiftUI
import UIKit

// MARK: - Two-Column Provider + Searchable Model Picker Popover

struct MacEditPilotModelPickerPopover: View {
  @Bindable var manager: LocalAIManager
  let onOpenConnections: (LocalAIProviderID) -> Void
  let onDismiss: () -> Void

  private enum RailTab: Hashable {
    case favorites
    case provider(LocalAIProviderID)
  }

  @State private var activeTab: RailTab = .provider(.claude)
  @State private var searchQuery = ""
  @State private var showOlderModels = false
  @State private var showAddCustomField = false
  @State private var customModelDraft = ""
  @State private var hoveredRowKey: String?

  private var visibleProviders: [LocalAIProviderID] { LocalAIProviderID.localProviders }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        providerRail
        Rectangle().fill(MacTheme.hairline).frame(width: 1)
        modelListColumn
      }
      .frame(height: 368)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)
      footerBar
    }
    .frame(width: 376)
    .background(MacTheme.panelBg)
    .onAppear {
      activeTab = .provider(manager.selectedProvider)
      if manager.activeStatus.ready {
        manager.refreshModels(for: manager.selectedProvider)
      }
    }
  }

  // MARK: - Left Vertical Provider Icon Rail

  private var providerRail: some View {
    VStack(spacing: 4) {
      railButton(
        tab: .favorites,
        symbol: "star.fill",
        tint: Color(red: 0.96, green: 0.76, blue: 0.26),
        statusColor: nil,
        tooltip: "Favorite models"
      )

      Rectangle()
        .fill(MacTheme.subtleLine)
        .frame(width: 24, height: 1)
        .padding(.vertical, 2)

      ForEach(LocalAIProviderID.localProviders) { id in
        let st = manager.status(for: id)
        railButton(
          tab: .provider(id),
          provider: id,
          symbol: id.sfSymbol,
          tint: id.accentColor,
          statusColor: st.ready ? Color(red: 0.25, green: 0.80, blue: 0.50) : (st.installed ? .orange : MacTheme.textMuted.opacity(0.45)),
          tooltip: "\(id.displayName) — \(st.ready ? "Connected" : (st.installed ? "Sign in needed" : "Not installed"))"
        )
      }

      Spacer(minLength: 0)
    }
    .padding(.vertical, 8)
    .frame(width: 48)
    .background(MacTheme.windowBg.opacity(0.75))
  }

  private func railButton(
    tab: RailTab,
    provider: LocalAIProviderID? = nil,
    symbol: String,
    tint: Color,
    statusColor: Color?,
    tooltip: String
  ) -> some View {
    let isSelected = (activeTab == tab)
    return Button {
      withAnimation(.easeOut(duration: 0.14)) {
        activeTab = tab
        showOlderModels = false
        showAddCustomField = false
      }
      if case .provider(let pid) = tab, manager.status(for: pid).ready {
        manager.refreshModels(for: pid)
      }
    } label: {
      ZStack {
        RoundedRectangle(cornerRadius: 7)
          .fill(isSelected ? MacTheme.controlBg : Color.clear)
          .frame(width: 34, height: 34)

        if let provider {
          LocalAIProviderIcon(provider: provider, size: 15, tint: isSelected ? tint : tint.opacity(0.72))
        } else {
          Image(systemName: symbol)
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(isSelected ? tint : tint.opacity(0.72))
        }

        if let statusColor {
          Circle()
            .fill(statusColor)
            .frame(width: 6.5, height: 6.5)
            .overlay(Circle().strokeBorder(MacTheme.windowBg, lineWidth: 1.2))
            .offset(x: 10, y: 10)
        }

        // Animated right-edge active indicator bar
        if isSelected {
          RoundedRectangle(cornerRadius: 1.5)
            .fill(MacTheme.accent)
            .frame(width: 2.5, height: 18)
            .offset(x: 21)
        }
      }
      .frame(width: 48, height: 36)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .help(tooltip)
  }

  // MARK: - Right Column: Search Bar + Live Models + Legacy + Custom Model

  private var modelListColumn: some View {
    VStack(spacing: 0) {
      // Search input
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(MacTheme.textMuted)
        TextField("Search models…", text: $searchQuery)
          .textFieldStyle(.plain)
          .font(.system(size: 11.5))
          .foregroundStyle(MacTheme.textPrimary)
        if !searchQuery.isEmpty {
          Button {
            searchQuery = ""
          } label: {
            Image(systemName: "xmark.circle.fill")
              .font(.system(size: 11))
              .foregroundStyle(MacTheme.textMuted)
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 9)
      .frame(height: 30)
      .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 6))
      .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
      .padding(.horizontal, 10)
      .padding(.top, 9)
      .padding(.bottom, 7)

      // Active provider header bar
      tabHeaderRow
        .padding(.horizontal, 10)
        .padding(.bottom, 6)

      Rectangle().fill(MacTheme.subtleLine).frame(height: 1)

      ScrollView {
        LazyVStack(alignment: .leading, spacing: 2) {
          let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
          if !trimmedQuery.isEmpty {
            searchResultsBody(query: trimmedQuery)
          } else {
            switch activeTab {
            case .favorites:
              favoritesBody
            case .provider(let pid):
              providerModelsBody(for: pid)
            }
          }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
      }
    }
  }

  @ViewBuilder
  private var tabHeaderRow: some View {
    switch activeTab {
    case .favorites:
      HStack(spacing: 6) {
        Text("Favorites")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(MacTheme.textPrimary)
        Spacer()
        Text("\(manager.favoriteEntries().count) starred")
          .font(.system(size: 10))
          .foregroundStyle(MacTheme.textMuted)
      }
    case .provider(let pid):
      let st = manager.status(for: pid)
      let allCount = manager.models(for: pid).count
      let isRefreshing = manager.discoveringModels.contains(pid)
      HStack(spacing: 6) {
        Text(pid.displayName)
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(MacTheme.textPrimary)
        Text("\(manager.modelSourceLabel(for: pid)) · \(allCount)")
          .font(.system(size: 9.5, weight: .medium))
          .foregroundStyle(MacTheme.textMuted)
          .padding(.horizontal, 5)
          .padding(.vertical, 1.5)
          .background(MacTheme.controlBg, in: Capsule())
        Spacer()
        Button {
          manager.refreshModels(for: pid)
        } label: {
          if isRefreshing {
            ProgressView().controlSize(.mini).tint(MacTheme.accent)
          } else {
            Image(systemName: "arrow.clockwise")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(MacTheme.textSecondary)
          }
        }
        .buttonStyle(.plain)
        .disabled(isRefreshing || !st.installed)
        .help("Refresh available models from \(pid.displayName)")
      }
    }
  }

  @ViewBuilder
  private var favoritesBody: some View {
    let favs = manager.favoriteEntries()
    if favs.isEmpty {
      VStack(spacing: 6) {
        Image(systemName: "star")
          .font(.system(size: 20))
          .foregroundStyle(MacTheme.textMuted)
          .padding(.top, 36)
        Text("No favorite models yet")
          .font(.system(size: 11.5, weight: .semibold))
          .foregroundStyle(MacTheme.textSecondary)
        Text("Star any model across Claude, ChatGPT, Grok, or Gemini to pin it here.")
          .font(.system(size: 10.5))
          .foregroundStyle(MacTheme.textMuted)
          .multilineTextAlignment(.center)
          .padding(.horizontal, 16)
      }
      .frame(maxWidth: .infinity)
    } else {
      ForEach(favs) { entry in
        modelRow(provider: entry.provider, model: entry.model, showProviderBadge: true)
      }
    }
  }

  @ViewBuilder
  private func searchResultsBody(query: String) -> some View {
    let matches: [LocalAIManager.FavoriteModelEntry] = visibleProviders.flatMap { pid in
      manager.models(for: pid).compactMap { m in
        if m.label.lowercased().contains(query) || m.id.lowercased().contains(query) || pid.displayName.lowercased().contains(query) {
          return LocalAIManager.FavoriteModelEntry(provider: pid, model: m)
        }
        return nil
      }
    }
    if matches.isEmpty {
      VStack(spacing: 6) {
        Text("No models matching \"\(searchQuery)\"")
          .font(.system(size: 11))
          .foregroundStyle(MacTheme.textMuted)
          .padding(.top, 28)
        if case .provider(let pid) = activeTab, LocalAIModelCatalog.isValidModelSlug(searchQuery) {
          Button {
            if manager.addCustomModel(searchQuery, for: pid) {
              manager.selectProvider(pid)
              onDismiss()
            }
          } label: {
            Text("Use \"\(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines))\" as custom \(pid.displayName) model")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(MacTheme.accent)
          }
          .buttonStyle(.plain)
        }
      }
      .frame(maxWidth: .infinity)
    } else {
      ForEach(matches) { entry in
        modelRow(provider: entry.provider, model: entry.model, showProviderBadge: true)
      }
    }
  }

  @ViewBuilder
  private func providerModelsBody(for pid: LocalAIProviderID) -> some View {
    let st = manager.status(for: pid)
    if !st.ready {
      HStack(spacing: 8) {
        Image(systemName: st.installed ? "person.crop.circle.badge.exclamationmark" : "arrow.down.circle")
          .font(.system(size: 13))
          .foregroundStyle(.orange)
        VStack(alignment: .leading, spacing: 1) {
          Text(st.installed ? "Sign in to \(pid.displayName)" : "\(pid.displayName) isn't installed yet")
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
          Text("Pick a model now or connect in one click.")
            .font(.system(size: 9.5))
            .foregroundStyle(MacTheme.textSecondary)
        }
        Spacer(minLength: 4)
        Button("Connect") {
          onOpenConnections(pid)
        }
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundStyle(MacTheme.accentForeground)
        .padding(.horizontal, 9)
        .frame(height: 22)
        .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
        .buttonStyle(.plain)
      }
      .padding(8)
      .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
      .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.orange.opacity(0.28), lineWidth: 1))
      .padding(.bottom, 6)
    }

    let all = manager.models(for: pid)
    let current = all.filter { !$0.isLegacy }
    let older = all.filter { $0.isLegacy }

    ForEach(current) { m in
      modelRow(provider: pid, model: m, showProviderBadge: false)
    }

    if !older.isEmpty {
      Button {
        withAnimation(.easeInOut(duration: 0.14)) { showOlderModels.toggle() }
      } label: {
        HStack(spacing: 5) {
          Image(systemName: showOlderModels ? "chevron.down" : "chevron.right")
            .font(.system(size: 8.5, weight: .bold))
          Text("Older models (\(older.count))")
            .font(.system(size: 10.5, weight: .medium))
          Spacer()
        }
        .foregroundStyle(MacTheme.textMuted)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if showOlderModels {
        ForEach(older) { m in
          modelRow(provider: pid, model: m, showProviderBadge: false)
        }
      }
    }

    // Inline "+ Add custom model ID" (never blocked by a catalog lag)
    if showAddCustomField {
      HStack(spacing: 5) {
        TextField("Model ID (e.g. gpt-6.2…)", text: $customModelDraft)
          .textFieldStyle(.plain)
          .font(.system(size: 11, design: .monospaced))
          .foregroundStyle(MacTheme.textPrimary)
          .padding(.horizontal, 7)
          .frame(height: 24)
          .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 5))
          .onSubmit { commitCustomModel(for: pid) }
        Button("Add") { commitCustomModel(for: pid) }
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(MacTheme.accentForeground)
          .padding(.horizontal, 8)
          .frame(height: 24)
          .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 5))
          .buttonStyle(.plain)
      }
      .padding(.horizontal, 6)
      .padding(.top, 4)
    } else {
      Button {
        withAnimation(.easeInOut(duration: 0.14)) { showAddCustomField = true }
      } label: {
        HStack(spacing: 5) {
          Image(systemName: "plus")
            .font(.system(size: 9.5, weight: .bold))
          Text("Add custom model ID…")
            .font(.system(size: 10.5, weight: .medium))
          Spacer()
        }
        .foregroundStyle(MacTheme.textMuted)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
  }

  private func modelRow(provider pid: LocalAIProviderID, model: LocalAIModelOption, showProviderBadge: Bool) -> some View {
    let rowKey = "\(pid.rawValue):\(model.id)"
    let isSelected = (manager.selectedProvider == pid && manager.selectedModel(for: pid) == model.id)
    let isFav = manager.isFavorite(provider: pid, modelID: model.id)
    let isHovered = (hoveredRowKey == rowKey)

    return HStack(spacing: 6) {
      Button {
        manager.pickModel(provider: pid, modelID: model.id)
        onDismiss()
      } label: {
        HStack(spacing: 6) {
          if showProviderBadge {
            Image(systemName: pid.sfSymbol)
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(pid.accentColor)
              .frame(width: 14)
          }

          VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 5) {
              Text(model.label)
                .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(MacTheme.textPrimary)
                .lineLimit(1)

              if let badge = model.badge {
                Text(badge)
                  .font(.system(size: 8.5, weight: .bold))
                  .foregroundStyle(badge == "New" ? MacTheme.accent : MacTheme.textSecondary)
                  .padding(.horizontal, 4.5)
                  .padding(.vertical, 1)
                  .background(
                    (badge == "New" ? MacTheme.accent.opacity(0.16) : MacTheme.controlBg),
                    in: RoundedRectangle(cornerRadius: 3.5)
                  )
              }
            }
            if model.label.lowercased() != model.id.lowercased() && model.id != "default" {
              Text(model.id)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(MacTheme.textMuted)
                .lineLimit(1)
            }
          }

          Spacer(minLength: 4)

          if isSelected {
            Image(systemName: "checkmark")
              .font(.system(size: 10.5, weight: .bold))
              .foregroundStyle(MacTheme.accent)
          }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      Button {
        manager.toggleFavorite(provider: pid, modelID: model.id)
      } label: {
        Image(systemName: isFav ? "star.fill" : "star")
          .font(.system(size: 10.5))
          .foregroundStyle(isFav ? Color(red: 0.96, green: 0.76, blue: 0.26) : MacTheme.textMuted.opacity(isHovered ? 0.85 : 0.35))
          .frame(width: 22, height: 22)
      }
      .buttonStyle(.plain)
      .help(isFav ? "Remove from favorites" : "Add to favorites")
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 5)
    .background(
      RoundedRectangle(cornerRadius: 6)
        .fill(isSelected ? MacTheme.accent.opacity(0.14) : (isHovered ? MacTheme.controlBg.opacity(0.8) : Color.clear))
    )
    .onHover { inside in
      hoveredRowKey = inside ? rowKey : (hoveredRowKey == rowKey ? nil : hoveredRowKey)
    }
  }

  private func commitCustomModel(for pid: LocalAIProviderID) {
    let trimmed = customModelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard manager.addCustomModel(trimmed, for: pid) else { return }
    manager.selectProvider(pid)
    customModelDraft = ""
    showAddCustomField = false
    onDismiss()
  }

  // MARK: - Popover Footer

  private var footerBar: some View {
    HStack {
      Button {
        let target: LocalAIProviderID
        if case .provider(let pid) = activeTab {
          target = pid
        } else {
          target = manager.selectedProvider
        }
        onOpenConnections(target)
      } label: {
        HStack(spacing: 5) {
          Image(systemName: "slider.horizontal.3")
            .font(.system(size: 10.5, weight: .semibold))
          Text("Connect & Manage Models…")
            .font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(MacTheme.textSecondary)
      }
      .buttonStyle(.plain)
      Spacer()
    }
    .padding(.horizontal, 12)
    .frame(height: 32)
    .background(MacTheme.headerBg.opacity(0.8))
  }
}

// MARK: - Reasoning Effort Pill

struct MacEditPilotEffortPicker: View {
  @Bindable var manager: LocalAIManager

  var body: some View {
    let provider = manager.selectedProvider
    let modelOpt = manager.selectedModelOption(for: provider)
    if !modelOpt.efforts.isEmpty, let current = manager.selectedEffort(for: provider) {
      Menu {
        Section("Reasoning Effort") {
          ForEach(modelOpt.efforts, id: \.self) { level in
            Button {
              manager.setSelectedEffort(level, for: provider)
            } label: {
              let label = LocalAIModelOption.effortDisplayName(level)
              if level == current {
                Label(label, systemImage: "checkmark")
              } else {
                Text(label)
              }
            }
          }
        }
      } label: {
        HStack(spacing: 4) {
          Image(systemName: "dial.medium")
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(MacTheme.accent)
          Text(LocalAIModelOption.effortDisplayName(current))
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(MacTheme.textSecondary)
            .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .frame(height: 24)
        .background(MacTheme.controlBg.opacity(0.75), in: Capsule())
        .overlay(Capsule().strokeBorder(MacTheme.subtleLine, lineWidth: 1))
      }
      .menuStyle(.button)
      .buttonStyle(.plain)
      .help("Adjust reasoning effort for \(modelOpt.label)")
    }
  }
}

// MARK: - Interactive Sign-In Progress & Browser Code Paste Card

struct LocalAISignInCodeBox: View {
  @Bindable var manager: LocalAIManager
  let provider: LocalAIProviderID
  var compact: Bool = false
  var autoFocus: Bool = true
  @Environment(\.openURL) private var openURL

  @State private var codeDraft = ""
  @State private var forceShowCodeField = false
  @FocusState private var codeFocused: Bool

  private var showCodeField: Bool {
    forceShowCodeField || manager.signInPromptText != nil || manager.signInCodeFeedback != nil
  }

  private var canSubmit: Bool {
    !codeDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !manager.signInCodeSubmitted
  }

  var body: some View {
    if manager.signingInProvider == provider {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .top, spacing: 8) {
          ProgressView().controlSize(.small).tint(MacTheme.accent).padding(.top, 2)
          VStack(alignment: .leading, spacing: 2) {
            Text(manager.signInCodeSubmitted ? "Verifying sign-in code…" : "Waiting for \(provider.displayName) sign-in…")
              .font(.system(size: compact ? 11.5 : 12, weight: .semibold))
              .foregroundStyle(MacTheme.textPrimary)
            if let last = manager.setupLog.last, !last.isEmpty {
              Text(last)
                .font(.system(size: compact ? 10 : 10.5))
                .foregroundStyle(MacTheme.textSecondary)
                .lineLimit(2)
            }
          }
          Spacer(minLength: 4)
          if !compact, let authURL = manager.signInAuthURL {
            openBrowserButton(authURL)
          }
          Button("Cancel") {
            codeDraft = ""
            forceShowCodeField = false
            manager.cancelSetup()
          }
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(MacTheme.textSecondary)
          .padding(.horizontal, 8)
          .frame(height: 24)
          .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
          .buttonStyle(.plain)
        }

        if compact, let authURL = manager.signInAuthURL {
          openBrowserButton(authURL)
        }

        if showCodeField {
          VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
              Image(systemName: "key.horizontal.fill")
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.accent)
              Text("If \(provider.displayName) gave you a code in your browser, paste it below:")
                .font(.system(size: compact ? 11 : 11.5, weight: .medium))
                .foregroundStyle(MacTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            }

            if compact {
              VStack(spacing: 7) {
                codeInputField
                HStack(spacing: 7) {
                  pasteButton
                  submitButton
                }
              }
            } else {
              HStack(spacing: 7) {
                codeInputField
                pasteButton
                submitButton
              }
            }

            if let feedback = manager.signInCodeFeedback, !feedback.isEmpty {
              HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                  .font(.system(size: 10.5))
                  .foregroundStyle(.orange)
                Text(feedback)
                  .font(.system(size: 11))
                  .foregroundStyle(.orange)
                  .fixedSize(horizontal: false, vertical: true)
              }
              .padding(.top, 2)
            }
          }
          .padding(10)
          .background(MacTheme.panelBg.opacity(0.9), in: RoundedRectangle(cornerRadius: 8))
          .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(MacTheme.accent.opacity(0.35), lineWidth: 1))
          .onAppear {
            if autoFocus {
              DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                codeFocused = true
              }
            }
          }
        } else {
          Button {
            withAnimation(.easeInOut(duration: 0.14)) { forceShowCodeField = true }
          } label: {
            HStack(spacing: 5) {
              Image(systemName: "keyboard")
                .font(.system(size: 10.5))
              Text("Browser gave you a code to paste?")
                .font(.system(size: 11, weight: .medium))
            }
            .foregroundStyle(MacTheme.accent)
          }
          .buttonStyle(.plain)
        }
      }
      .padding(12)
      .background(MacTheme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
      .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(MacTheme.accent.opacity(0.30), lineWidth: 1))
      .onDisappear {
        codeDraft = ""
        forceShowCodeField = false
      }
    }
  }

  private func openBrowserButton(_ authURL: URL) -> some View {
    Button {
      openURL(authURL)
    } label: {
      HStack(spacing: 4) {
        Text("Open sign-in page")
        Image(systemName: "arrow.up.right")
          .font(.system(size: 9, weight: .bold))
      }
      .font(.system(size: 10.5, weight: .semibold))
      .foregroundStyle(MacTheme.accent)
      .padding(.horizontal, 8)
      .frame(height: 24)
      .background(MacTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
    }
    .buttonStyle(.plain)
  }

  private var codeInputField: some View {
    SecureField("Paste sign-in code here…", text: $codeDraft)
      .textFieldStyle(.plain)
      .autocorrectionDisabled()
      .textInputAutocapitalization(.never)
      .font(.system(size: 12, design: .monospaced))
      .foregroundStyle(MacTheme.textPrimary)
      .focused($codeFocused)
      .padding(.horizontal, 10)
      .frame(height: 32)
      .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 7))
      .overlay(
        RoundedRectangle(cornerRadius: 7)
          .strokeBorder(codeFocused ? MacTheme.accent : MacTheme.accent.opacity(0.45), lineWidth: 1)
      )
      .onSubmit {
        if canSubmit { submit() }
      }
  }

  private var pasteButton: some View {
    Button {
      if let clip = UIPasteboard.general.string {
        codeDraft = clip.trimmingCharacters(in: .whitespacesAndNewlines)
        codeFocused = true
      }
    } label: {
      HStack(spacing: 4) {
        Image(systemName: "doc.on.clipboard")
          .font(.system(size: 10.5))
        Text("Paste")
          .font(.system(size: 11.5, weight: .semibold))
      }
      .foregroundStyle(MacTheme.textPrimary)
      .padding(.horizontal, 10)
      .frame(maxWidth: compact ? .infinity : nil)
      .frame(height: 32)
      .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 7))
    }
    .buttonStyle(.plain)
    .help("Paste code from clipboard")
  }

  private var submitButton: some View {
    Button {
      submit()
    } label: {
      Text(manager.signInCodeSubmitted ? "Submitting…" : "Submit Code")
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(MacTheme.accentForeground)
        .padding(.horizontal, 12)
        .frame(maxWidth: compact ? .infinity : nil)
        .frame(height: 32)
        .background(
          canSubmit ? MacTheme.accent : MacTheme.accent.opacity(0.4),
          in: RoundedRectangle(cornerRadius: 7)
        )
    }
    .buttonStyle(.plain)
    .disabled(!canSubmit)
  }

  private func submit() {
    guard canSubmit else { return }
    let trimmed = codeDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    if manager.submitSignInCode(trimmed) {
      codeDraft = ""
    }
  }
}

// MARK: - Top-Level Connections Sheet Tabs (Providers & Models | External Apps (MCP))

enum MacConnectionsTab: String, CaseIterable, Identifiable {
  case providers
  case mcp

  var id: String { rawValue }

  var title: String {
    switch self {
    case .providers: "Providers & Models"
    case .mcp: "External Apps (MCP)"
    }
  }

  var icon: String {
    switch self {
    case .providers: "point.3.connected.trianglepath.dotted"
    case .mcp: "cable.connector"
    }
  }
}

// MARK: - "Connect Providers & MCP" Sheet (Providers & Models + External Apps MCP Hub)

struct MacProvidersConnectionSheet: View {
  @Bindable var manager: LocalAIManager
  let initialProvider: LocalAIProviderID
  var initialTab: MacConnectionsTab = .providers
  @Environment(\.dismiss) private var dismiss

  private var connector: LocalConnector { .shared }

  @State private var topTab: MacConnectionsTab = .providers
  @State private var selectedTab: LocalAIProviderID = .claude
  @State private var showAPIKey = false
  @State private var apiKeyDraft = ""
  @State private var customModelDraft = ""
  @State private var binaryPathDraft = ""
  @State private var showAdvanced = false
  @State private var showOlderInCard = false
  @State private var showLog = false
  @State private var copiedCustomJSON = false
  @State private var customJSONProblem: String? = nil

  private let modelGridColumns = [
    GridItem(.flexible(), spacing: 8),
    GridItem(.flexible(), spacing: 8)
  ]

  private let mcpGridColumns = [
    GridItem(.flexible(), spacing: 12),
    GridItem(.flexible(), spacing: 12)
  ]

  var body: some View {
    VStack(spacing: 0) {
      // Sheet Top Bar
      HStack(spacing: 12) {
        ZStack {
          RoundedRectangle(cornerRadius: 8)
            .fill(MacTheme.accent.opacity(0.18))
            .frame(width: 34, height: 34)
          Image(systemName: topTab.icon)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(MacTheme.accent)
        }
        VStack(alignment: .leading, spacing: 2) {
          Text("AI Edit Connections")
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(MacTheme.textPrimary)
          Text(
            topTab == .providers
              ? "Connect your subscriptions locally on this Mac — AI Edit discovers live models automatically."
              : "Edit the open timeline straight from Antigravity, Claude, Codex, Cursor, Gemini CLI, or any MCP app."
          )
            .font(.system(size: 12))
            .foregroundStyle(MacTheme.textSecondary)
        }
        Spacer()
        if topTab == .providers {
          Button {
            manager.refreshProviders()
          } label: {
            HStack(spacing: 5) {
              if manager.detecting {
                ProgressView().controlSize(.mini).tint(MacTheme.accent)
              } else {
                Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold))
              }
              Text("Refresh All").font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(MacTheme.textSecondary)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 7))
          }
          .buttonStyle(.plain)
          .disabled(manager.detecting)
        }

        Button("Done") { dismiss() }
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(MacTheme.accentForeground)
          .padding(.horizontal, 16)
          .frame(height: 30)
          .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 7))
          .buttonStyle(.plain)
      }
      .padding(.horizontal, 20)
      .padding(.top, 14)
      .padding(.bottom, 10)
      .background(MacTheme.headerBg)

      // Top-level Tab Switcher: Providers & Models | External Apps (MCP)
      HStack(spacing: 8) {
        ForEach(MacConnectionsTab.allCases) { tab in
          let active = (topTab == tab)
          Button {
            withAnimation(.easeInOut(duration: 0.14)) { topTab = tab }
          } label: {
            HStack(spacing: 6) {
              Image(systemName: tab.icon)
                .font(.system(size: 11.5, weight: .semibold))
              Text(tab.title)
                .font(.system(size: 12, weight: .semibold))
              if tab == .mcp && connector.on {
                Circle()
                  .fill(Color(red: 0.25, green: 0.80, blue: 0.50))
                  .frame(width: 6.5, height: 6.5)
              }
            }
            .foregroundStyle(active ? MacTheme.accentForeground : MacTheme.textSecondary)
            .padding(.horizontal, 12)
            .frame(height: 29)
            .background(
              active ? MacTheme.accent : MacTheme.controlBg.opacity(0.8),
              in: RoundedRectangle(cornerRadius: 7)
            )
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("mac.connectionsTab.\(tab.rawValue)")
        }
        Spacer()
      }
      .padding(.horizontal, 20)
      .padding(.bottom, 12)
      .background(MacTheme.headerBg)

      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      if topTab == .providers {
        // Master-Detail Split: Left Provider Cards List | Right Selected Provider Detail Card
        HStack(spacing: 0) {
          providerListSidebar
          Rectangle().fill(MacTheme.hairline).frame(width: 1)
          providerDetailPane
        }
      } else {
        externalAppsMCPPane
      }
    }
    .frame(minWidth: 680, idealWidth: 920, minHeight: 540, idealHeight: 700)
    .background(MacTheme.windowBg)
    .macControls()
    .presentationSizing(.fitted)
    .background {
      Button("Close") { dismiss() }
        .keyboardShortcut(.cancelAction)
        .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
    .onAppear {
      topTab = initialTab
      selectedTab = initialProvider
      binaryPathDraft = manager.customBinaryPath(for: selectedTab)
    }
    .onChange(of: selectedTab) { _, next in
      binaryPathDraft = manager.customBinaryPath(for: next)
      showAPIKey = false
      apiKeyDraft = ""
      customModelDraft = ""
      showOlderInCard = false
    }
  }

  private var providerListSidebar: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("PROVIDERS")
        .font(.system(size: 10, weight: .bold))
        .foregroundStyle(MacTheme.textMuted)
        .padding(.horizontal, 8)
        .padding(.top, 4)

      ForEach(LocalAIProviderID.localProviders) { id in
        let st = manager.status(for: id)
        let active = (selectedTab == id)
        let isCurrentInPilot = (manager.selectedProvider == id)
        let modelCount = manager.models(for: id).count

        Button {
          selectedTab = id
        } label: {
          HStack(spacing: 10) {
            ZStack {
              RoundedRectangle(cornerRadius: 8)
                .fill(id.accentColor.opacity(active ? 0.24 : 0.14))
                .frame(width: 34, height: 34)
              LocalAIProviderIcon(provider: id, size: 17)
            }
            VStack(alignment: .leading, spacing: 3) {
              HStack(spacing: 6) {
                Text(id.displayName)
                  .font(.system(size: 13, weight: .semibold))
                  .foregroundStyle(MacTheme.textPrimary)
                if isCurrentInPilot {
                  Text("Active")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(MacTheme.accent)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(MacTheme.accent.opacity(0.16), in: Capsule())
                }
                Spacer(minLength: 2)
                Circle()
                  .fill(st.ready ? Color(red: 0.25, green: 0.80, blue: 0.50) : (st.installed ? .orange : MacTheme.textMuted.opacity(0.45)))
                  .frame(width: 8, height: 8)
              }
              Text(
                st.ready
                  ? (st.accountEmail.isEmpty ? "\(modelCount) models · Ready" : st.accountEmail)
                  : (st.installed ? "Sign in needed" : "Not installed")
              )
              .font(.system(size: 11))
              .foregroundStyle(MacTheme.textMuted)
              .lineLimit(1)
              .truncationMode(.middle)
            }
          }
          .padding(.horizontal, 10)
          .padding(.vertical, 9)
          .background(
            RoundedRectangle(cornerRadius: 9)
              .fill(active ? MacTheme.panelBg : Color.clear)
          )
          .overlay(
            RoundedRectangle(cornerRadius: 9)
              .strokeBorder(active ? MacTheme.accent.opacity(0.45) : Color.clear, lineWidth: 1)
          )
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
      }

      Spacer()

      Button {
        withAnimation(.easeInOut(duration: 0.14)) { topTab = .mcp }
      } label: {
        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 6) {
            Image(systemName: "cable.connector")
              .font(.system(size: 11.5, weight: .semibold))
              .foregroundStyle(MacTheme.accent)
            Text("External Apps (MCP)")
              .font(.system(size: 11.5, weight: .semibold))
              .foregroundStyle(MacTheme.textPrimary)
            Spacer()
            Image(systemName: "chevron.right")
              .font(.system(size: 10, weight: .semibold))
              .foregroundStyle(MacTheme.textMuted)
          }
          Text("Edit right from Antigravity, Claude Desktop, Claude Code, Codex, Cursor, or Gemini CLI.")
            .font(.system(size: 10.5))
            .foregroundStyle(MacTheme.textMuted)
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
        }
        .padding(11)
        .background(MacTheme.panelBg.opacity(0.85), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
      }
      .buttonStyle(.plain)

      VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 6) {
          Image(systemName: "lock.shield")
            .font(.system(size: 11.5))
            .foregroundStyle(MacTheme.accent)
          Text("Private & Local")
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
        }
        Text("Local AI tools run on your Mac without shell access. Once you allow AI Edit's notice, they can edit your VidAgent projects.")
          .font(.system(size: 10.5))
          .foregroundStyle(MacTheme.textMuted)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(11)
      .background(MacTheme.panelBg.opacity(0.75), in: RoundedRectangle(cornerRadius: 9))
    }
    .padding(14)
    .frame(width: 244)
    .background(MacTheme.windowBg)
  }

  private var providerDetailPane: some View {
    let id = selectedTab
    let st = manager.status(for: id)
    let allModels = manager.models(for: id)
    let currentModels = allModels.filter { !$0.isLegacy }
    let olderModels = allModels.filter { $0.isLegacy }
    let customList = manager.customModels[id] ?? []
    let isDiscovering = manager.discoveringModels.contains(id)

    return ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        // 1. Status Header Card
        HStack(spacing: 14) {
          ZStack {
            RoundedRectangle(cornerRadius: 11)
              .fill(id.accentColor.opacity(0.20))
              .frame(width: 48, height: 48)
            LocalAIProviderIcon(provider: id, size: 22)
          }
          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
              Text(id.displayName)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(MacTheme.textPrimary)
              statusPill(for: st)
            }
            if st.ready && !st.accountEmail.isEmpty {
              Text("\(st.accountEmail) · \(st.authSummary)\(st.version.isEmpty ? "" : " · \(st.version)")")
                .font(.system(size: 12))
                .foregroundStyle(MacTheme.textSecondary)
            } else if st.ready {
              Text("\(st.authSummary)\(st.version.isEmpty ? "" : " · \(st.version)")")
                .font(.system(size: 12))
                .foregroundStyle(MacTheme.textSecondary)
            } else {
              Text(id.signInHint)
                .font(.system(size: 12))
                .foregroundStyle(MacTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
          Spacer()
          if st.ready && manager.selectedProvider != id {
            Button {
              manager.selectProvider(id)
              dismiss()
            } label: {
              Text("Use in AI Edit")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(MacTheme.accentForeground)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
          }
        }
        .padding(16)
        .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(MacTheme.subtleLine, lineWidth: 1))

        // 2. Setup & Authentication Card
        VStack(alignment: .leading, spacing: 11) {
          Text("CONNECTION")
            .font(.system(size: 10.5, weight: .bold))
            .foregroundStyle(MacTheme.textMuted)

          // Step 1: CLI Install row
          let cliTitle = id.cliDisplayLabel(binaryName: st.binaryName)
          VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
              Image(systemName: st.installed ? "checkmark.circle.fill" : "arrow.down.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(st.installed ? Color(red: 0.25, green: 0.80, blue: 0.50) : MacTheme.accent)
              VStack(alignment: .leading, spacing: 2) {
                Text(st.installed ? "\(cliTitle) installed" : "Install \(cliTitle)")
                  .font(.system(size: 13, weight: .semibold))
                  .foregroundStyle(MacTheme.textPrimary)
                if st.installed && !st.binaryPath.isEmpty {
                  Text(st.binaryPath)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(MacTheme.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                }
              }
              Spacer()
              if !st.installed {
                Link(destination: id.installURL) {
                  HStack(spacing: 5) {
                    Text("Install Guide")
                      .font(.system(size: 12, weight: .semibold))
                    Image(systemName: "arrow.up.right")
                      .font(.system(size: 10, weight: .semibold))
                  }
                  .foregroundStyle(MacTheme.accentForeground)
                  .padding(.horizontal, 14)
                  .frame(height: 30)
                  .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 7))
                }
              }
            }
            if id == .gemini && st.installed && st.binaryName != "agy" {
              Text("Using Gemini CLI (gemini). For Gemini 4 Neon and Antigravity account sign-in, install Antigravity CLI (agy) or set Advanced › Custom CLI binary path to ~/.local/bin/agy.")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 25)
            }
          }
          .padding(12)
          .background(MacTheme.windowBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 9))

          // Step 2: Account Sign-In / API Key row
          VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
              Image(systemName: st.signedIn ? "checkmark.circle.fill" : "person.crop.circle")
                .font(.system(size: 15))
                .foregroundStyle(st.signedIn ? Color(red: 0.25, green: 0.80, blue: 0.50) : (st.installed ? MacTheme.accent : MacTheme.textMuted))
              VStack(alignment: .leading, spacing: 2) {
                Text(st.signedIn ? "Signed in (\(st.authSummary))" : "Sign in with your \(id.displayName) subscription")
                  .font(.system(size: 13, weight: .semibold))
                  .foregroundStyle(st.installed ? MacTheme.textPrimary : MacTheme.textMuted)
                Text(
                  id == .gemini && (st.binaryName == "agy" || !st.installed)
                    ? "Uses your Antigravity App login on this Mac (or connect with a Gemini API key below)."
                    : "Opens \(id.displayName)'s official sign-in page in your browser. If it gives you a code, paste it below."
                )
                  .font(.system(size: 11))
                  .foregroundStyle(MacTheme.textMuted)
              }
              Spacer()
              if st.installed {
                Button {
                  manager.signIn(id)
                } label: {
                  HStack(spacing: 5) {
                    if manager.signingInProvider == id { ProgressView().controlSize(.mini).tint(st.signedIn ? MacTheme.textPrimary : MacTheme.accentForeground) }
                    Text(manager.signingInProvider == id ? "Signing in…" : (st.signedIn ? "Re-sign in" : "Sign in"))
                      .font(.system(size: 12, weight: .semibold))
                  }
                  .foregroundStyle(st.signedIn ? MacTheme.textPrimary : MacTheme.accentForeground)
                  .padding(.horizontal, 14)
                  .frame(height: 30)
                  .background(st.signedIn ? MacTheme.buttonBg : MacTheme.accent, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .disabled(manager.isSettingUp)
              }
            }

            if st.installed {
              HStack(spacing: 10) {
                Button {
                  withAnimation(.easeInOut(duration: 0.14)) { showAPIKey.toggle() }
                } label: {
                  HStack(spacing: 4) {
                    Image(systemName: showAPIKey ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold))
                    Text(st.hasAPIKey ? "Update API key (Keychain)" : "Or use an API key (saved in macOS Keychain)")
                      .font(.system(size: 11))
                  }
                  .foregroundStyle(MacTheme.textMuted)
                }
                .buttonStyle(.plain)

                if st.hasAPIKey {
                  Spacer()
                  Button("Remove API key") {
                    manager.clearAPIKey(id)
                  }
                  .font(.system(size: 11, weight: .medium))
                  .foregroundStyle(.orange)
                  .buttonStyle(.plain)
                }
              }
              .padding(.leading, 26)

              if showAPIKey {
                HStack(spacing: 8) {
                  SecureField(id.apiKeyPlaceholder, text: $apiKeyDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 7))
                  Button("Save Key") {
                    let trimmed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    apiKeyDraft = ""
                    showAPIKey = false
                    manager.signIn(id, apiKey: trimmed)
                  }
                  .font(.system(size: 11.5, weight: .semibold))
                  .foregroundStyle(MacTheme.accentForeground)
                  .padding(.horizontal, 12)
                  .frame(height: 30)
                  .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 7))
                  .buttonStyle(.plain)
                }
                .padding(.leading, 26)
              }
            }
          }
          .padding(12)
          .background(MacTheme.windowBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 9))

          // Interactive sign-in progress + browser code paste box (or installer progress)
          LocalAISignInCodeBox(manager: manager, provider: id, compact: false, autoFocus: true)

          // If another provider is currently signing in, surface it with quick Switch & Cancel actions
          if manager.isSettingUp, !manager.isSettingUp(id),
             let activeOwner = manager.signingInProvider {
            HStack(spacing: 8) {
              ProgressView().controlSize(.mini).tint(MacTheme.accent)
              Text("Sign-in is active for \(activeOwner.displayName).")
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.textSecondary)
              Spacer()
              Button("Switch to \(activeOwner.displayName)") {
                selectedTab = activeOwner
              }
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(MacTheme.accent)
              .buttonStyle(.plain)
              Button("Cancel") {
                manager.cancelSetup()
              }
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(MacTheme.textSecondary)
              .buttonStyle(.plain)
            }
            .padding(10)
            .background(MacTheme.controlBg.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
          }

          if manager.setupOwnerProvider == id, let err = manager.setupError, !err.isEmpty {
            Text(err)
              .font(.system(size: 11.5))
              .foregroundStyle(.orange)
              .fixedSize(horizontal: false, vertical: true)
              .padding(10)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
          }

          if manager.setupOwnerProvider == id, !manager.setupLog.isEmpty {
            Button {
              showLog.toggle()
            } label: {
              HStack(spacing: 4) {
                Image(systemName: showLog ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold))
                Text(showLog ? "Hide output" : "Show installer/sign-in output (\(manager.setupLog.count) lines)")
                  .font(.system(size: 10.5))
              }
              .foregroundStyle(MacTheme.textMuted)
            }
            .buttonStyle(.plain)
            if showLog {
              ScrollView {
                Text(manager.setupLog.joined(separator: "\n"))
                  .font(.system(size: 10.5, design: .monospaced))
                  .foregroundStyle(MacTheme.textSecondary)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .textSelection(.enabled)
              }
              .frame(maxHeight: 110)
              .padding(10)
              .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 7))
            }
          }
        }
        .padding(16)
        .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(MacTheme.subtleLine, lineWidth: 1))

        // 3. Available & Custom Models Card (2-column grid for spacious readability)
        VStack(alignment: .leading, spacing: 12) {
          HStack {
            VStack(alignment: .leading, spacing: 2) {
              Text("MODELS (\(allModels.count))")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(MacTheme.textMuted)
              Text("Source: \(manager.modelSourceLabel(for: id))")
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.textSecondary)
            }
            Spacer()
            Button {
              manager.refreshModels(for: id)
            } label: {
              HStack(spacing: 5) {
                if isDiscovering {
                  ProgressView().controlSize(.mini).tint(MacTheme.accent)
                } else {
                  Image(systemName: "arrow.clockwise").font(.system(size: 10.5, weight: .semibold))
                }
                Text(isDiscovering ? "Scanning…" : "Refresh Models")
                  .font(.system(size: 11.5, weight: .semibold))
              }
              .foregroundStyle(MacTheme.textPrimary)
              .padding(.horizontal, 11)
              .frame(height: 28)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .disabled(isDiscovering || !st.installed)
          }

          LazyVGrid(columns: modelGridColumns, spacing: 8) {
            ForEach(currentModels) { m in
              settingsModelRow(provider: id, model: m)
            }
          }

          if !olderModels.isEmpty {
            Button {
              withAnimation(.easeInOut(duration: 0.14)) { showOlderInCard.toggle() }
            } label: {
              HStack(spacing: 5) {
                Image(systemName: showOlderInCard ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold))
                Text("Older models (\(olderModels.count))").font(.system(size: 11.5, weight: .medium))
                Spacer()
              }
              .foregroundStyle(MacTheme.textMuted)
              .padding(.vertical, 4)
            }
            .buttonStyle(.plain)
            if showOlderInCard {
              LazyVGrid(columns: modelGridColumns, spacing: 8) {
                ForEach(olderModels) { m in
                  settingsModelRow(provider: id, model: m)
                }
              }
            }
          }

          // Custom Model IDs editor
          VStack(alignment: .leading, spacing: 7) {
            Text("Custom models")
              .font(.system(size: 11.5, weight: .semibold))
              .foregroundStyle(MacTheme.textSecondary)
            HStack(spacing: 8) {
              TextField("Add any model slug (e.g. gpt-6.2, claude-…)", text: $customModelDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(MacTheme.textPrimary)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 7))
                .onSubmit { addCustomFromSheet(for: id) }
              Button("Add") { addCustomFromSheet(for: id) }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(MacTheme.textPrimary)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(MacTheme.buttonBg, in: RoundedRectangle(cornerRadius: 7))
                .buttonStyle(.plain)
            }
            if !customList.isEmpty {
              ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                  ForEach(customList, id: \.self) { slug in
                    HStack(spacing: 5) {
                      Text(slug).font(.system(size: 11, design: .monospaced)).foregroundStyle(MacTheme.textPrimary)
                      Button {
                        manager.removeCustomModel(slug, for: id)
                      } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(MacTheme.textMuted)
                      }
                      .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(MacTheme.controlBg, in: Capsule())
                  }
                }
              }
            }
          }
          .padding(.top, 4)
        }
        .padding(16)
        .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(MacTheme.subtleLine, lineWidth: 1))

        // 4. Advanced: Custom Binary Path Override
        VStack(alignment: .leading, spacing: 8) {
          Button {
            withAnimation(.easeInOut(duration: 0.14)) { showAdvanced.toggle() }
          } label: {
            HStack(spacing: 5) {
              Image(systemName: showAdvanced ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .bold))
              Text("Advanced · Custom CLI binary path")
                .font(.system(size: 11.5, weight: .medium))
              Spacer()
            }
            .foregroundStyle(MacTheme.textMuted)
          }
          .buttonStyle(.plain)

          if showAdvanced {
            HStack(spacing: 8) {
              TextField("Auto-detected from PATH (leave blank for default)", text: $binaryPathDraft)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(MacTheme.textPrimary)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 7))
              Button("Apply") {
                manager.setCustomBinaryPath(binaryPathDraft, for: id)
              }
              .font(.system(size: 11.5, weight: .semibold))
              .foregroundStyle(MacTheme.textPrimary)
              .padding(.horizontal, 12)
              .frame(height: 30)
              .background(MacTheme.buttonBg, in: RoundedRectangle(cornerRadius: 7))
              .buttonStyle(.plain)
              if !manager.customBinaryPath(for: id).isEmpty {
                Button("Reset") {
                  binaryPathDraft = ""
                  manager.setCustomBinaryPath("", for: id)
                }
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.textSecondary)
                .buttonStyle(.plain)
              }
            }
            if let binErr = manager.binaryPathError[id], !binErr.isEmpty {
              Text(binErr)
                .font(.system(size: 11))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
        }
        .padding(14)
        .background(MacTheme.panelBg.opacity(0.75), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(MacTheme.subtleLine, lineWidth: 1))
      }
      .padding(20)
    }
    .background(MacTheme.windowBg)
  }

  private func statusPill(for st: LocalAIProviderStatus) -> some View {
    let text = st.ready ? "Connected" : (st.installed ? "Sign in needed" : "Not installed")
    let color: Color = st.ready ? Color(red: 0.25, green: 0.80, blue: 0.50) : (st.installed ? .orange : MacTheme.textMuted)
    return HStack(spacing: 5) {
      Circle().fill(color).frame(width: 6.5, height: 6.5)
      Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 3)
    .background(color.opacity(0.14), in: Capsule())
  }

  private func settingsModelRow(provider pid: LocalAIProviderID, model: LocalAIModelOption) -> some View {
    let isActive = (manager.selectedProvider == pid && manager.selectedModel(for: pid) == model.id)
    let isFav = manager.isFavorite(provider: pid, modelID: model.id)
    return HStack(spacing: 8) {
      VStack(alignment: .leading, spacing: 2) {
        HStack(spacing: 5) {
          Text(model.label)
            .font(.system(size: 12, weight: isActive ? .semibold : .medium))
            .foregroundStyle(MacTheme.textPrimary)
            .lineLimit(1)
          if let badge = model.badge {
            Text(badge)
              .font(.system(size: 8.5, weight: .bold))
              .foregroundStyle(badge == "New" ? MacTheme.accent : MacTheme.textSecondary)
              .padding(.horizontal, 5)
              .padding(.vertical, 1.5)
              .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 4))
          }
        }
        if model.label.lowercased() != model.id.lowercased() && model.id != "default" {
          Text(model.id)
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(MacTheme.textMuted)
            .lineLimit(1)
            .truncationMode(.middle)
        }
      }
      Spacer(minLength: 4)
      Button {
        manager.toggleFavorite(provider: pid, modelID: model.id)
      } label: {
        Image(systemName: isFav ? "star.fill" : "star")
          .font(.system(size: 12))
          .foregroundStyle(isFav ? Color(red: 0.96, green: 0.76, blue: 0.26) : MacTheme.textMuted)
      }
      .buttonStyle(.plain)

      Button {
        manager.pickModel(provider: pid, modelID: model.id)
        dismiss()
      } label: {
        Text(isActive ? "Active" : "Use")
          .font(.system(size: 11, weight: .semibold))
          .foregroundStyle(isActive ? MacTheme.accent : MacTheme.textPrimary)
          .padding(.horizontal, 10)
          .frame(height: 24)
          .background(isActive ? MacTheme.accent.opacity(0.16) : MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 6))
      }
      .buttonStyle(.plain)
    }
    .padding(.horizontal, 11)
    .padding(.vertical, 8)
    .background(MacTheme.windowBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
    .overlay(
      RoundedRectangle(cornerRadius: 8)
        .strokeBorder(isActive ? MacTheme.accent.opacity(0.45) : Color.clear, lineWidth: 1)
    )
  }

  private func addCustomFromSheet(for pid: LocalAIProviderID) {
    let trimmed = customModelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return }
    manager.addCustomModel(trimmed, for: pid)
    customModelDraft = ""
  }

  // MARK: - External Apps (MCP) Tab

  private var externalAppsMCPPane: some View {
    let previewHelper = LocalConnector.helperPath
      ?? "/Applications/VidAgent Open.app/Contents/PlugIns/VidAgentLocalAI.bundle/Contents/MacOS/vidagent-mcp-bridge"
    let snippetPreview = LocalConnector.customMCPJSONString(helper: previewHelper, clientID: LocalConnector.customClientID) ?? ""

    return ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        if !LocalAIConsent.shared.granted {
          HStack(spacing: 10) {
            Image(systemName: "hand.raised.fill")
              .font(.system(size: 14))
              .foregroundStyle(MacTheme.accent)
            VStack(alignment: .leading, spacing: 2) {
              Text("Allow AI Edit's one-time notice first")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(MacTheme.textPrimary)
              Text("External apps share the same one-time permission before editing your VidAgent projects.")
                .font(.system(size: 11))
                .foregroundStyle(MacTheme.textSecondary)
            }
            Spacer()
            Button("Review in AI Edit") {
              manager.requestConsentForConnector()
              dismiss()
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(MacTheme.accentForeground)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 7))
            .buttonStyle(.plain)
          }
          .padding(14)
          .background(MacTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
          .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(MacTheme.accent.opacity(0.4), lineWidth: 1))
        }

        // Section 1: Local Mac MCP (adds VidAgent to the MCP settings of desktop apps & CLIs)
        VStack(alignment: .leading, spacing: 12) {
          HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
              Text("LOCAL MAC MCP · INSTANT · EDITS OPEN TIMELINE")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(MacTheme.textMuted)
              Text("Connects directly to the project open on this Mac with zero upload, live preview, and native ⌘Z undo.")
                .font(.system(size: 12))
                .foregroundStyle(MacTheme.textSecondary)
            }
            Spacer()
            if connector.on {
              HStack(spacing: 5) {
                Circle().fill(Color(red: 0.25, green: 0.80, blue: 0.50)).frame(width: 7, height: 7)
                Text("Bridge active")
                  .font(.system(size: 11, weight: .semibold))
                  .foregroundStyle(Color(red: 0.25, green: 0.80, blue: 0.50))
              }
              .padding(.horizontal, 9)
              .padding(.vertical, 4)
              .background(Color(red: 0.25, green: 0.80, blue: 0.50).opacity(0.14), in: Capsule())
            }
          }

          LazyVGrid(columns: mcpGridColumns, spacing: 10) {
            ForEach(LocalConnector.App.allCases) { app in
              mcpAppCard(app)
            }
          }

          // Any Other MCP App (Copy MCP JSON)
          VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
              Image(systemName: "doc.on.clipboard")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(MacTheme.accent)
              VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                  Text("Any Other MCP App (Copy MCP JSON)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(MacTheme.textPrimary)
                  if connector.customEnabled {
                    Text("Bridge enabled")
                      .font(.system(size: 9.5, weight: .bold))
                      .foregroundStyle(Color(red: 0.25, green: 0.80, blue: 0.50))
                      .padding(.horizontal, 6)
                      .padding(.vertical, 2)
                      .background(Color(red: 0.25, green: 0.80, blue: 0.50).opacity(0.14), in: Capsule())
                  }
                }
                Text("Paste into any stdio MCP client on this Mac — copying automatically enables the local bridge.")
                  .font(.system(size: 11))
                  .foregroundStyle(MacTheme.textSecondary)
              }
              Spacer()
              if connector.customEnabled {
                Button("Turn off") {
                  connector.disableCustomBridge()
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(MacTheme.textSecondary)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(MacTheme.controlBg, in: RoundedRectangle(cornerRadius: 7))
                .buttonStyle(.plain)
              }
              Button {
                customJSONProblem = nil
                if !LocalAIConsent.shared.granted {
                  manager.requestConsentForConnector()
                  dismiss()
                  return
                }
                if let json = connector.customMCPJSON(enableBridge: true) {
                  manager.startLocalConnector()
                  UIPasteboard.general.string = json
                  copiedCustomJSON = true
                  Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    copiedCustomJSON = false
                  }
                } else {
                  customJSONProblem = "This copy of VidAgent doesn't have its local AI helper."
                }
              } label: {
                HStack(spacing: 5) {
                  Image(systemName: copiedCustomJSON ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11, weight: .semibold))
                  Text(copiedCustomJSON ? "Copied JSON" : "Copy MCP JSON")
                    .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(MacTheme.accentForeground)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(MacTheme.accent, in: RoundedRectangle(cornerRadius: 7))
              }
              .buttonStyle(.plain)
              .accessibilityIdentifier("localConnector.copyJSON")
            }

            if !snippetPreview.isEmpty {
              ScrollView(.horizontal, showsIndicators: false) {
                Text(snippetPreview)
                  .font(.system(size: 10.5, design: .monospaced))
                  .foregroundStyle(MacTheme.textSecondary)
                  .textSelection(.enabled)
              }
              .padding(10)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(MacTheme.windowBg, in: RoundedRectangle(cornerRadius: 8))
            }

            if let customJSONProblem {
              Text(customJSONProblem)
                .font(.system(size: 11))
                .foregroundStyle(.orange)
            }
          }
          .padding(14)
          .background(MacTheme.windowBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
          .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(MacTheme.subtleLine, lineWidth: 1))

          Text("Restart desktop apps (Antigravity, Claude Desktop, Cursor) once after adding; CLI tools pick it up right away. Existing config files are backed up (.before-vidagent) and your own vidagent entry is never overwritten.")
            .font(.system(size: 11))
            .foregroundStyle(MacTheme.textMuted)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .background(MacTheme.panelBg, in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(MacTheme.subtleLine, lineWidth: 1))

      }
      .padding(20)
    }
    .background(MacTheme.windowBg)
    .accessibilityIdentifier("localConnector")
  }

  @ViewBuilder
  private func mcpAppCard(_ app: LocalConnector.App) -> some View {
    let added = connector.added(app)
    VStack(alignment: .leading, spacing: 8) {
      HStack(alignment: .top, spacing: 8) {
        ZStack {
          RoundedRectangle(cornerRadius: 7)
            .fill(app.accentColor.opacity(0.16))
            .frame(width: 28, height: 28)
          if let asset = app.assetIconName {
            Image(asset)
              .resizable()
              .renderingMode(.template)
              .scaledToFit()
              .foregroundStyle(app.accentColor)
              .frame(width: 15, height: 15)
          } else {
            Image(systemName: app.fallbackSymbol)
              .font(.system(size: 13, weight: .semibold))
              .foregroundStyle(app.accentColor)
          }
          if added {
            Image(systemName: "checkmark.circle.fill")
              .font(.system(size: 10, weight: .bold))
              .foregroundStyle(Color(red: 0.25, green: 0.80, blue: 0.50))
              .background(Circle().fill(MacTheme.windowBg).frame(width: 9, height: 9))
              .offset(x: 11, y: 11)
          }
        }
        .padding(.top, 1)

        VStack(alignment: .leading, spacing: 2) {
          Text(app.name)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(MacTheme.textPrimary)
          Text(app.subtitle)
            .font(.system(size: 11))
            .foregroundStyle(MacTheme.textSecondary)
            .lineLimit(1)
        }
        Spacer(minLength: 4)

        Button(added ? "Remove" : "Add") {
          if added {
            connector.remove(app)
          } else if !LocalAIConsent.shared.granted {
            manager.requestConsentForConnector()
            dismiss()
          } else if connector.add(app) {
            manager.startLocalConnector()
          }
        }
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(added ? MacTheme.textSecondary : MacTheme.accentForeground)
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(added ? MacTheme.controlBg : MacTheme.accent, in: RoundedRectangle(cornerRadius: 6))
        .buttonStyle(.plain)
        .accessibilityIdentifier("localConnector.\(app.rawValue)")
        .help(added ? "Remove VidAgent from \(app.settingsName)" : "Add VidAgent MCP server to \(app.settingsName)")
      }

      Text(app.displayConfigPath)
        .font(.system(size: 10.5, design: .monospaced))
        .foregroundStyle(MacTheme.textMuted)
        .lineLimit(1)
        .truncationMode(.middle)

      if let problem = connector.problem[app] {
        Text(problem)
          .font(.system(size: 10.5))
          .foregroundStyle(.orange)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(MacTheme.windowBg.opacity(0.65), in: RoundedRectangle(cornerRadius: 9))
    .overlay(
      RoundedRectangle(cornerRadius: 9)
        .strokeBorder(added ? Color(red: 0.25, green: 0.80, blue: 0.50).opacity(0.35) : MacTheme.subtleLine, lineWidth: 1)
    )
  }
}

// MARK: - Saved Chats List (this project's Edit Pilot chats, kept on this Mac)

/// The Edit Pilot's chat list: this project's saved chats, newest first, with search, rename and delete.
struct MacEditPilotChatList: View {
  @Bindable var manager: LocalAIManager
  let onDismiss: () -> Void

  @State private var query = ""
  @State private var renaming: EditPilotChatSummary?
  @State private var renameText = ""
  @State private var deleting: EditPilotChatSummary?

  private var shown: [EditPilotChatSummary] {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !q.isEmpty else { return manager.chatSummaries }
    return manager.chatSummaries.filter { $0.searchText.contains(q) }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 6) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 10.5, weight: .semibold))
          .foregroundStyle(MacTheme.textMuted)
        TextField("Search chats", text: $query)
          .textFieldStyle(.plain)
          .font(.system(size: 11.5))
          .foregroundStyle(MacTheme.textPrimary)
        Button {
          manager.newConversation()
          onDismiss()
        } label: {
          Label("New chat", systemImage: "square.and.pencil")
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(MacTheme.accent)
        }
        .buttonStyle(.plain)
        .disabled(manager.working)
        .help("New chat (⇧⌘L)")
      }
      .padding(.horizontal, 10)
      .frame(height: 34)
      .background(MacTheme.headerBg)
      Rectangle().fill(MacTheme.hairline).frame(height: 1)

      if shown.isEmpty {
        Text(manager.chatSummaries.isEmpty ? "No saved chats for this video yet." : "No chats match.")
          .font(.system(size: 11))
          .foregroundStyle(MacTheme.textMuted)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 22)
      } else {
        ScrollView {
          LazyVStack(spacing: 2) {
            ForEach(shown) { chat in row(chat) }
          }
          .padding(6)
        }
        .frame(maxHeight: 340)
      }

      Rectangle().fill(MacTheme.hairline).frame(height: 1)
      Text("Chats are saved on this Mac only.")
        .font(.system(size: 9.5))
        .foregroundStyle(MacTheme.textMuted)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }
    .frame(width: 300)
    .background(MacTheme.panelBg)
    .alert("Rename chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
      TextField("Title", text: $renameText)
      Button("Rename") {
        if let r = renaming { manager.renameChat(r.id, to: renameText) }
        renaming = nil
      }
      Button("Cancel", role: .cancel) { renaming = nil }
    }
    .alert("Delete this chat?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
      Button("Delete", role: .destructive) {
        if let d = deleting { manager.deleteChat(d.id) }
        deleting = nil
      }
      Button("Cancel", role: .cancel) { deleting = nil }
    } message: {
      Text("The chat is removed from this Mac. The edits it made stay in your video.")
    }
  }

  private func row(_ chat: EditPilotChatSummary) -> some View {
    let current = chat.id == manager.currentChatID
    return Button {
      manager.openChat(chat.id)
      onDismiss()
    } label: {
      HStack(spacing: 8) {
        Image(systemName: current ? "bubble.left.and.text.bubble.right.fill" : "bubble.left.and.text.bubble.right")
          .font(.system(size: 10.5))
          .foregroundStyle(current ? MacTheme.accent : MacTheme.textMuted)
        VStack(alignment: .leading, spacing: 1) {
          Text(chat.title.isEmpty ? "Untitled chat" : chat.title)
            .font(.system(size: 11.5, weight: current ? .semibold : .medium))
            .foregroundStyle(MacTheme.textPrimary)
            .lineLimit(1)
          Text("\(chat.updatedAt.formatted(.relative(presentation: .named))) · \(chat.messageCount) message\(chat.messageCount == 1 ? "" : "s")")
            .font(.system(size: 9.5))
            .foregroundStyle(MacTheme.textMuted)
        }
        Spacer(minLength: 4)
        Menu {
          Button {
            renameText = chat.title
            renaming = chat
          } label: { Label("Rename…", systemImage: "pencil") }
          Button(role: .destructive) {
            deleting = chat
          } label: { Label("Delete…", systemImage: "trash") }
            .disabled(current && manager.working)
        } label: {
          Image(systemName: "ellipsis")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(MacTheme.textMuted)
            .frame(width: 20, height: 20)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .background(current ? MacTheme.accent.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(manager.working && !current)
    .contextMenu {
      Button("Rename…") { renameText = chat.title; renaming = chat }
      Button("Delete…", role: .destructive) { deleting = chat }
    }
    .accessibilityIdentifier("mac.editPilotChat.\(chat.id.uuidString)")
  }
}
