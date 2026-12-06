#if os(macOS)
  import AppKit
  import FleckCore
  import Foundation
  import SwiftUI

  enum AgentProfilesPresentation {
    static func active(_ profiles: [AgentIntegrationProfile]) -> [AgentIntegrationProfile] {
      profiles.filter { !$0.isRevoked }
    }

    static func title(_ profile: AgentIntegrationProfile) -> String {
      AgentIntegrationKind(rawValue: profile.displayName)?.settingsTitle ?? profile.displayName
    }
  }

  enum AgentEventOwnerPresentation {
    static let observationPermissionDescription =
      "Event observation is off by default. Allowing it lets this profile request subscriptions; "
      + "you must separately approve each subscription and, if desired, automatic renewal for the same scope and host."
    static let renewalConsentDescription =
      "Approving or resuming enables delivery. Leave automatic renewal off for delivery-only approval; "
      + "select it only for this same event scope and callback host. Data an agent already received cannot be recalled."
    static let receiptDescription =
      "A callback receipt confirms the endpoint accepted the event; it does not confirm that an agent read or acted on it."
    static let globalPrivacyDescription =
      "These exclusions apply across every agent profile, separately from each profile’s access settings, "
      + "and override existing grants. Turning one off may restore access through an existing grant "
      + "but never creates a new one; folder exclusions also cover notes in that folder."
    static let removalConfirmationDescription =
      "Removing stops future delivery and deletes pending events. Data an agent already received cannot be recalled."
    static let chatGPTConnectionDescription =
      "OpenAI’s Secure MCP Tunnel can connect a configured stdio MCP server without public exposure "
      + "in ChatGPT developer mode. A Fleck connection still needs separate setup and a connection test; "
      + "no tunnel or account is configured here."

    static func operationErrorDescription(_ sanitizedError: String) -> String {
      sanitizedError
    }

    static func eventTitle(_ event: AgentEventName) -> String {
      switch event {
      case .noteCreated: "Note created"
      case .noteUpdated: "Note updated"
      case .taskStateChanged: "Task state changed"
      }
    }

    static func scopeSummary(
      for scope: AgentEventScope,
      in workspace: Workspace
    ) -> String {
      switch scope {
      case .note(let noteID):
        guard let note = workspace.notes.first(where: { $0.id == noteID }) else {
          return "Note unavailable"
        }
        return "Note “\(note.displayTitle)”"
      case .folder(let folderID):
        guard let folder = workspace.folders.first(where: { $0.id == folderID }) else {
          return "Folder unavailable"
        }
        return "Folder “\(folder.name)”"
      }
    }

    static func callbackHost(from callbackHost: String) -> String {
      let candidate =
        callbackHost.contains("://")
        ? callbackHost
        : "https://\(callbackHost)"
      guard let host = URLComponents(string: candidate)?.host, !host.isEmpty else {
        return "Host unavailable"
      }
      return host
    }

    static func statusTitle(for state: AgentEventOwnerState) -> String {
      switch state {
      case .awaitingApproval: "Awaiting owner approval"
      case .awaitingVerification: "Awaiting callback verification"
      case .enabled: "Enabled"
      case .paused: "Paused"
      case .pausedCapacity: "Paused at capacity"
      case .pausedHistory: "Paused for history recovery"
      case .retrying: "Retrying"
      case .stopped: "Stopped"
      case .expired: "Expired"
      case .unavailable: "Unavailable"
      }
    }

    static func statusDetail(for state: AgentEventOwnerState) -> String {
      switch state {
      case .awaitingApproval:
        "Owner approval is required; delivery stays paused."
      case .awaitingVerification:
        "Callback verification is pending; delivery stays paused."
      case .enabled:
        "Owner-approved event delivery is active for this subscription."
      case .paused:
        "Delivery is paused until you approve and resume."
      case .pausedCapacity:
        "Pending events are retained. An in-flight delivery may free capacity; "
          + "a fully blocked backlog cannot be resumed from this row. "
          + "Pause or remove the subscription to stop it."
      case .pausedHistory:
        "Required history is unavailable, so delivery remains paused. "
          + "Fleck cannot replay that history or silently restart this subscription."
      case .retrying:
        "Delivery retry is in progress; a callback receipt is still required."
      case .stopped:
        "This subscription is stopped. Restore its profile and required access, "
          + "then refresh status."
      case .expired:
        "This subscription expired. Ask the client to request a fresh subscription, "
          + "then review and approve that request. New subscriptions start at the "
          + "current event head; Fleck does not replay prior history."
      case .unavailable:
        "This subscription is unavailable. Restore the profile, access, or local "
          + "availability, then refresh status."
      }
    }

    static func approvalActionTitle(
      for state: AgentEventOwnerState,
      allowsAutomaticRenewal: Bool
    ) -> String? {
      switch state {
      case .awaitingApproval, .awaitingVerification, .paused:
        return "Approve & Resume"
      case .enabled, .retrying:
        return allowsAutomaticRenewal ? nil : "Approve Renewal"
      case .pausedCapacity, .pausedHistory, .stopped, .expired, .unavailable:
        return nil
      }
    }

    static func canPause(_ state: AgentEventOwnerState) -> Bool {
      switch state {
      case .paused: false
      default: true
      }
    }
  }

  struct AgentEventOwnerConsentSelection {
    private var optedInGenerations: [String: UUID] = [:]

    func allowsAutomaticRenewal(for subscription: AgentEventOwnerSummary) -> Bool {
      guard let generationID = subscription.consentGenerationID else { return false }
      return optedInGenerations[subscription.id] == generationID
    }

    mutating func setAutomaticRenewal(
      _ enabled: Bool,
      for subscription: AgentEventOwnerSummary
    ) {
      if enabled, let generationID = subscription.consentGenerationID {
        optedInGenerations[subscription.id] = generationID
      } else {
        optedInGenerations.removeValue(forKey: subscription.id)
      }
    }

    func approvalOptions(
      for subscription: AgentEventOwnerSummary
    ) -> (enabled: Bool, allowsAutomaticRenewal: Bool) {
      (
        enabled: true,
        allowsAutomaticRenewal: allowsAutomaticRenewal(for: subscription)
      )
    }

    mutating func consumeApprovalOptions(
      for subscription: AgentEventOwnerSummary
    ) -> (enabled: Bool, allowsAutomaticRenewal: Bool) {
      let options = approvalOptions(for: subscription)
      setAutomaticRenewal(false, for: subscription)
      return options
    }

    func canApplyApproval(for subscription: AgentEventOwnerSummary) -> Bool {
      switch subscription.state {
      case .enabled, .retrying:
        allowsAutomaticRenewal(for: subscription)
      default:
        true
      }
    }
  }

  enum AgentSetupRowID: Hashable {
    case client(AgentInstallClient)
    case integration(AgentIntegrationKind)

    var integration: AgentIntegrationKind? {
      if case .integration(let integration) = self { return integration }
      return nil
    }

    var client: AgentInstallClient? {
      if case .client(let client) = self { return client }
      return nil
    }
  }

  struct AgentSettingsView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.settingsSearchRequest) private var searchRequest
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckChromeAppearance) private var chromeAppearance
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FleckReduceMotion private var reduceMotion
    @Environment(\.fleckUIFont) private var uiFont
    @State private var cursorSetupTask: Task<Void, Never>?
    @State private var cursorAttemptID = UUID()
    @State private var expiredCursorNotice: CursorSetupNotice?
    @State private var visualStudioCodeSetupTask: Task<Void, Never>?
    @State private var promptSetupTask: Task<Void, Never>?
    @State private var manualProfileTask: Task<Void, Never>?
    @State private var promptCopyFeedback: String?
    @State private var promptSetupTarget: AgentSetupRowID?
    @State private var profileForCapabilities: AgentIntegrationProfile?
    @State private var manualSetupClient: AgentInstallClient?
    @State private var expandedProvider: AgentSetupRowID?
    @State private var setupProfileIDs: [AgentSetupRowID: UUID] = [:]
    @State private var setupFormat: AgentManualSetupFormat = .command
    @State private var copiedSetup: [AgentSetupCopy: UUID] = [:]
    @State private var failedCopy: AgentSetupCopy?
    @State private var profilePendingRevocation: AgentIntegrationProfile?
    @State private var setupStepReveal: Set<AgentSetupRowID> = []
    @State private var showsAgentActivity = false
    private let copyText: @MainActor (String) -> Bool

    init(copyText: @escaping @MainActor (String) -> Bool = { value in
      NSPasteboard.general.clearContents()
      return NSPasteboard.general.setString(value, forType: .string)
    }) {
      self.copyText = copyText
    }

    private var darkSolid: Bool {
      SettingsPaperStyle.applies(theme: theme, chromeAppearance: chromeAppearance)
    }

    private var integrationActions: AnyLayout {
      darkSolid && !dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(HStackLayout(spacing: 8))
        : AnyLayout(VStackLayout(alignment: darkSolid ? .leading : .trailing, spacing: 6))
    }

    var body: some View {
      VStack(alignment: .leading, spacing: darkSolid ? 11 : 16) {
        if darkSolid {
          SettingsPageHeader(
            section: .agents,
            title: "Connect an AI app",
            description:
              "Fleck only shares the notes you choose. New profiles start with no note access.",
            searchRequest: searchRequest
          )
          .frame(minHeight: 55, alignment: .topLeading)
          paperConnectionProviders
          agentCleanupFeedback
        } else {
          availableIntegrations
          connectedProfiles
          setupInstructions
          agentCleanupFeedback
        }
      }
      .onChange(of: searchRequest?.id, initial: true) { _, _ in
        revealSearchTarget()
      }
      .onChange(of: appState.cursorSetupStatus, initial: true) { _, status in
        guard darkSolid, status == .manualFallback || status == .profileSelectionRequired else {
          return
        }
        if expandedProvider == nil { expandedProvider = .client(.cursor) }
      }
      .onChange(of: appState.visualStudioCodeSetupStatus, initial: true) { _, status in
        guard darkSolid, status == .manualFallback || status == .profileSelectionRequired else {
          return
        }
        if expandedProvider == nil { expandedProvider = .client(.visualStudioCode) }
      }
      .onDisappear {
        cancelCursorSetup()
        visualStudioCodeSetupTask?.cancel()
        promptSetupTask?.cancel()
        manualProfileTask?.cancel()
      }
      .confirmationDialog(
        "Revoke access for this profile?",
        isPresented: Binding(get: { profilePendingRevocation != nil }, set: {
          if !$0 { profilePendingRevocation = nil }
        }),
        presenting: profilePendingRevocation
      ) { profile in
        Button("Revoke", role: .destructive) {
          profilePendingRevocation = nil
          Task { await appState.revokeAgentProfile(profile) }
        }
        Button("Cancel", role: .cancel) { profilePendingRevocation = nil }
      } message: { profile in
        Text("Revoke local access for \(AgentProfilesPresentation.title(profile)). This does not delete your notes.")
      }
      .sheet(item: $profileForCapabilities) { profile in
        if let capabilities = appState.capabilityProfile(profile.id) {
          AgentCapabilityEditorView(
            profile: profile,
            capabilities: capabilities
          )
          .environmentObject(appState)
          .environment(\.fleckThemeSnapshot, theme)
          .environment(\.fleckChromeAppearance, chromeAppearance)
        }
      }
      .sheet(isPresented: $showsAgentActivity) {
        AgentActivityView(
          notesChrome: nil,
          onOpenNote: { noteID in
            showsAgentActivity = false
            appState.select(noteID)
          },
          onDismiss: { showsAgentActivity = false }
        )
        .environmentObject(appState)
        .environment(\.fleckThemeSnapshot, theme)
        .environment(\.fleckChromeAppearance, chromeAppearance)
        .frame(minWidth: 520, minHeight: 420)
      }
    }

    private func revealSearchTarget() {
      guard darkSolid else { return }
      switch searchRequest?.anchor {
      case .agentIntegration(.claudeCode):
        expandedProvider = .integration(.claudeCode)
      case .agentIntegration(.codex):
        expandedProvider = .integration(.codex)
      case .agentsSetup, .agentIntegration(.genericCLI):
        expandedProvider = .integration(.genericCLI)
      case .agentsCursor:
        expandedProvider = .client(.cursor)
      case .agentsVisualStudioCode:
        expandedProvider = .client(.visualStudioCode)
      case .agentsOpenCode:
        expandedProvider = .integration(.openCode)
      case .agentsAntigravity:
        expandedProvider = .integration(.antigravity)
      case .agentsGitHubCopilot:
        expandedProvider = .integration(.githubCopilot)
      case .agentsConnectedProfiles:
        expandedProvider = nil
      default:
        break
      }
    }

    @ViewBuilder
    private var agentCleanupFeedback: some View {
      if let message = appState.agentConnectorLifecycleMessage {
        Text("The local connector couldn’t get ready. \(message)")
          .font(.caption)
          .foregroundStyle(theme.color(.error))
      }
      if let error = appState.agentCleanupError {
        Text(error)
          .font(.caption)
          .foregroundStyle(theme.color(.error))
      }
    }

    private var availableIntegrations: some View {
      VStack(alignment: .leading, spacing: 8) {
        Text("Available Integrations")
          .font(.headline)
        Text("Copy a setup prompt and paste it into your AI app, or open setup in Cursor.")
          .font(.callout)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        VStack(alignment: .leading, spacing: 8) {
          cursorIntegrationRow.settingsSearchAnchor(.agentsCursor, request: searchRequest)
          SettingsPreferenceRow("Visual Studio Code", detail: "Review local MCP setup in VS Code before installing.") {
            Button("Open in VS Code") { beginVisualStudioCodeSetup() }
              .disabled(isCursorSetupBlocked)
          }
          .accessibilityElement(children: .contain)
          .settingsSearchAnchor(.agentsVisualStudioCode, request: searchRequest)
          visualStudioCodeSetupFeedback
          ForEach(AgentIntegrationKind.settingsOptions) { integration in
            SettingsPaperRowSeparator()
            integrationRow(integration)
          }
        }
        promptSetupStatus
      }
    }

    private var paperConnectionProviders: some View {
      VStack(alignment: .leading, spacing: 14) {
        paperProviderGroup("Open in app") {
          paperProviderSection(
            .client(.cursor),
            title: AgentInstallClient.cursor.rawValue,
            detail: "Installs from Cursor",
            mark: .cursor,
            anchor: .agentsCursor
          )
          SettingsPaperRowSeparator()
          paperProviderSection(
            .client(.visualStudioCode),
            title: AgentInstallClient.visualStudioCode.rawValue,
            detail: "Installs from VS Code · also GitHub Copilot",
            mark: .visualStudioCode,
            anchor: .agentsVisualStudioCode
          )
        }
        paperProviderGroup("Copy setup") {
          paperProviderSection(
            .integration(.claudeCode),
            title: AgentIntegrationKind.claudeCode.settingsTitle,
            detail: "Terminal command",
            mark: .claude,
            anchor: .agentIntegration(.claudeCode)
          )
          SettingsPaperRowSeparator()
          paperProviderSection(
            .integration(.codex),
            title: AgentIntegrationKind.codex.settingsTitle,
            detail: "Terminal command",
            mark: .codex,
            anchor: .agentIntegration(.codex)
          )
          SettingsPaperRowSeparator()
          paperProviderSection(
            .integration(.openCode),
            title: AgentIntegrationKind.openCode.settingsTitle,
            detail: "opencode.json",
            mark: .openCode,
            anchor: .agentsOpenCode
          )
          SettingsPaperRowSeparator()
          paperProviderSection(
            .integration(.githubCopilot),
            title: "GitHub Copilot CLI",
            detail: "~/.copilot/mcp-config.json",
            mark: .githubCopilot,
            anchor: .agentsGitHubCopilot
          )
          SettingsPaperRowSeparator()
          paperProviderSection(
            .integration(.antigravity),
            title: AgentIntegrationKind.antigravity.settingsTitle,
            detail: "mcp_config.json",
            mark: .antigravity,
            anchor: .agentsAntigravity
          )
          SettingsPaperRowSeparator()
          paperProviderSection(
            .integration(.genericCLI),
            title: AgentIntegrationKind.genericCLI.settingsTitle,
            detail: "JSON or command & arguments",
            mark: nil,
            anchor: .agentIntegration(.genericCLI)
          )
          .settingsSearchAnchor(.agentsSetup, request: searchRequest)
        }
      }
      .settingsSearchAnchor(.agentsConnectedProfiles, request: searchRequest)
    }

    private func paperProviderGroup<Content: View>(
      _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
      VStack(alignment: .leading, spacing: 7) {
        Text(title.uppercased())
          .font(uiFont.font(size: SettingsPaperStyle.scaled(11, for: dynamicTypeSize), weight: .semibold))
          .tracking(uiFont.fontName == nil ? 1.1 : 0.4)
          .foregroundStyle(SettingsPaperStyle.groupLabel(theme))
          .frame(minHeight: 14, alignment: .leading)
          .accessibilityAddTraits(.isHeader)
        VStack(alignment: .leading, spacing: 0) { content() }
          .padding(.vertical, 1)
          .settingsPaperCard()
      }
    }

    private func paperProviderSection(
      _ row: AgentSetupRowID,
      title: String,
      detail: String,
      mark: AgentSettingsPaperProviderMark?,
      anchor: SettingsSearchTarget
    ) -> some View {
      let profiles = managedProfiles(for: row)
      let isExpanded = expandedProvider == row
      let disclosureTitle = isExpanded ? "Hide" : profiles.isEmpty ? "Set up" : "Manage"
      return VStack(alignment: .leading, spacing: 0) {
        paperProviderRow(
          title: title,
          detail: providerRowDetail(row, fallback: detail),
          mark: mark,
          disclosureTitle: disclosureTitle,
          isExpanded: isExpanded,
          accessibilityLabel: "\(disclosureTitle) \(title)",
          onToggle: { toggleProvider(row) }
        )
        if isExpanded {
          Group {
            if showsSetupSteps(for: row) {
              paperSetupSteps(for: row)
            } else {
              paperManagePanel(for: row)
            }
          }
          .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 16 : 60)
          .padding(.trailing, 16)
          .padding(.top, 12)
          .padding(.bottom, 14)
          .transition(.opacity)
        }
      }
      .accessibilityElement(children: .contain)
      .settingsSearchAnchor(anchor, request: searchRequest)
    }

    private func paperProviderRow(
      title: String,
      detail: Text,
      mark: AgentSettingsPaperProviderMark?,
      disclosureTitle: String,
      isExpanded: Bool,
      accessibilityLabel: String,
      onToggle: @escaping () -> Void
    ) -> some View {
      let layout = dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        : AnyLayout(HStackLayout(spacing: 12))
      return layout {
        HStack(spacing: 12) {
          Group {
            if let mark {
              mark
            } else {
              Image(systemName: "ellipsis")
                .font(.system(size: 20))
                .foregroundStyle(SettingsPaperStyle.glyph(theme))
            }
          }
          .frame(width: 32, height: 32)
          .accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 2) {
            Text(title)
              .font(uiFont.font(size: SettingsPaperStyle.scaled(13, for: dynamicTypeSize), weight: .medium))
              .foregroundStyle(SettingsPaperStyle.title(theme))
            detail
              .lineLimit(1)
              .truncationMode(.tail)
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        AgentProviderDisclosure(
          title: disclosureTitle,
          isExpanded: isExpanded,
          accessibilityLabel: accessibilityLabel,
          action: onToggle
        )
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
      .frame(minHeight: 55, alignment: .leading)
    }

    private func showsSetupSteps(for row: AgentSetupRowID) -> Bool {
      if managedProfiles(for: row).isEmpty { return true }
      guard let client = row.client else { return false }
      let status =
        client == .cursor ? cursorPresentationStatus : visualStudioCodePresentationStatus
      return status.isError
    }

    private func toggleProvider(_ row: AgentSetupRowID) {
      let animation = AppMotion(reduceMotion: reduceMotion).reveal
      withAnimation(animation) {
        if expandedProvider == row {
          expandedProvider = nil
          setupStepReveal.remove(row)
          manualSetupClient = nil
        } else {
          expandedProvider = row
          copiedSetup.removeAll()
          failedCopy = nil
          promptCopyFeedback = nil
          promptSetupTarget = nil
          manualSetupClient = nil
          setupStepReveal = []
        }
      }
    }

    private var activeProfiles: [AgentIntegrationProfile] {
      AgentProfilesPresentation.active(appState.agentProfiles)
    }

    private static let namedProviderDisplayNames: Set<String> = [
      AgentInstallClient.cursor.rawValue,
      AgentInstallClient.visualStudioCode.rawValue,
      AgentIntegrationKind.codex.displayName,
      AgentIntegrationKind.claudeCode.displayName,
      AgentIntegrationKind.openCode.displayName,
      AgentIntegrationKind.antigravity.displayName,
      AgentIntegrationKind.githubCopilot.displayName,
    ]

    private func managedProfiles(for row: AgentSetupRowID) -> [AgentIntegrationProfile] {
      switch row {
      case .client(let client):
        return activeProfiles.filter { $0.displayName == client.rawValue }
      case .integration(.genericCLI):
        return activeProfiles.filter {
          !Self.namedProviderDisplayNames.contains($0.displayName)
        }
      case .integration(let integration):
        return activeProfiles.filter { $0.displayName == integration.displayName }
      }
    }

    private func setupProfiles(for row: AgentSetupRowID) -> [AgentIntegrationProfile] {
      managedProfiles(for: row).filter { appState.capabilityProfile($0.id) != nil }
    }

    private func providerProfileName(_ row: AgentSetupRowID) -> String {
      switch row {
      case .client(let client):
        return client.rawValue
      case .integration(let integration):
        return integration.displayName
      }
    }

    private func providerDisplayName(_ row: AgentSetupRowID) -> String {
      switch row {
      case .client(.cursor):
        return AgentInstallClient.cursor.rawValue
      case .client(.visualStudioCode):
        return AgentInstallClient.visualStudioCode.rawValue
      case .integration(let integration):
        return integration.settingsTitle
      }
    }

    private func defaultAddButtonTitle(_ row: AgentSetupRowID) -> String {
      switch row {
      case .client(let client):
        return "Add \(client.rawValue)"
      case .integration(let integration):
        return integration.addButtonTitle
      }
    }

    private func providerRowDetail(_ row: AgentSetupRowID, fallback: String) -> Text {
      let profiles = managedProfiles(for: row)
      let pointSize = SettingsPaperStyle.scaled(11, for: dynamicTypeSize)
      let tertiary = SettingsPaperStyle.groupLabel(theme)
      guard !profiles.isEmpty else {
        return Text(fallback)
          .font(uiFont.font(size: pointSize))
          .foregroundColor(tertiary)
      }
      let latest = profiles.max { lhs, rhs in
        (lhs.lastConnectedAt ?? .distantPast) < (rhs.lastConnectedAt ?? .distantPast)
      }
      guard let latest, let lastContact = latest.lastConnectedAt else {
        return Text("Waiting for first request · profile ready")
          .font(uiFont.font(size: pointSize))
          .foregroundColor(tertiary)
      }
      let count = noteCount(for: latest)
      let relative = lastContact.formatted(
        .relative(presentation: .named, unitsStyle: .abbreviated)
      )
      return Text("Connected")
        .font(uiFont.font(size: pointSize, weight: .medium))
        .foregroundColor(SettingsPaperStyle.title(theme))
        + Text(" · \(count == 1 ? "1 note" : "\(count) notes") · last request \(relative)")
        .font(uiFont.font(size: pointSize))
        .foregroundColor(tertiary)
    }

    private func paperSetupSteps(for row: AgentSetupRowID) -> some View {
      let profiles = setupProfiles(for: row)
      let hasProfile = !profiles.isEmpty
      return VStack(alignment: .leading, spacing: 16) {
        paperProfileStep(row: row, profiles: profiles)
        paperProviderStep(for: row, hasProfile: hasProfile)
        paperVerifyStep(for: row, hasProfile: hasProfile)
        paperSetupFooter(row: row)
      }
    }

    private func paperProfileStep(
      row: AgentSetupRowID, profiles: [AgentIntegrationProfile]
    ) -> some View {
      let name = providerDisplayName(row)
      let layout = dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        : AnyLayout(HStackLayout(spacing: 10))
      return paperSetupStep(1, title: profiles.isEmpty ? "Create a profile" : "Choose a profile") {
        VStack(alignment: .leading, spacing: 6) {
          if profiles.isEmpty {
            addButton(for: row, selectForSetup: true, title: "Create \(name) profile")
              .buttonStyle(AgentSettingsPaperButton(primary: true))
            paperCaption("Starts with no note access. Share notes with it afterwards.")
          } else {
            layout {
              Picker("Profile", selection: setupSelection(for: row, profiles: profiles)) {
                Text("Choose a profile").tag(nil as UUID?)
                ForEach(profiles) { profile in
                  Text(
                    "\(AgentProfilesPresentation.title(profile)) · "
                      + profile.createdAt.formatted(date: .abbreviated, time: .shortened)
                  )
                  .tag(Optional(profile.id))
                }
              }
              .labelsHidden()
              .pickerStyle(.menu)
              .controlSize(.small)
              .frame(maxWidth: .infinity, alignment: .leading)
              addButton(for: row, selectForSetup: true, title: "New profile")
                .buttonStyle(AgentSettingsPaperButton())
            }
            paperCaption("Uses this profile’s note access. New profiles start with none.")
          }
        }
      }
    }

    private func paperProviderStep(for row: AgentSetupRowID, hasProfile: Bool) -> some View {
      Group {
        switch row {
        case .client(let client):
          paperClientInstallStep(for: client)
        case .integration(.claudeCode), .integration(.codex):
          if let integration = row.integration {
            paperTerminalSetupStep(for: integration)
          }
        case .integration(.openCode), .integration(.antigravity), .integration(.githubCopilot):
          if let integration = row.integration {
            paperConfigurationSetupStep(for: integration)
          }
        case .integration(.genericCLI):
          paperManualSetupStep(hasProfile: hasProfile)
        case .integration(.kimi):
          EmptyView()
        }
      }
      .opacity(hasProfile ? 1 : 0.55)
    }

    private func paperTerminalSetupStep(for integration: AgentIntegrationKind) -> some View {
      let row = AgentSetupRowID.integration(integration)
      let values = paperSetupValues(for: row)
      let command = values?.terminalCommand(for: integration)
      let isExample = command == nil
      let action: AgentSetupCopy = isExample ? .terminalExample(integration) : .terminal(integration)
      let example = integration == .codex
        ? "codex mcp add fleck-example -- /path/to/fleck mcp --profile PROFILE_ID"
        : "\(AgentClientSetup.claudeCodeCommandPrefix) fleck-example -- /path/to/fleck mcp --profile PROFILE_ID"
      return paperSetupStep(2, title: "Run in Terminal") {
        VStack(alignment: .leading, spacing: 8) {
          paperCodeBlock(command ?? example, action: action, isExample: isExample) {
            let current = paperSetupValues(for: row)?.terminalCommand(for: integration)
            return isExample ? (current == nil ? example : nil) : current
          }
          paperCaption(
            integration == .codex
              ? "Paste and run it in Terminal on this Mac."
              : "Run it from your project folder. The connection applies to that project only."
          )
          copyError(for: [action])
        }
      }
    }

    private func paperConfigurationSetupStep(for integration: AgentIntegrationKind) -> some View {
      let row = AgentSetupRowID.integration(integration)
      let values = paperSetupValues(for: row)
      let configuration = values?.configuration(for: integration)
        ?? AgentPaperSetupValues.exampleConfiguration(for: integration)
      let action = values.map { AgentSetupCopy.configuration($0.profileID) }
        ?? AgentSetupCopy.configurationExample(integration)
      return paperSetupStep(2, title: "Add to \(configurationFileName(integration))") {
        VStack(alignment: .leading, spacing: 8) {
          paperCodeBlock(configuration, action: action, isExample: values == nil) {
            currentConfiguration(for: integration, action: action)
          }
          paperCaption(configurationCaption(integration))
          copyError(for: [action])
        }
      }
    }

    private func paperClientInstallStep(for client: AgentInstallClient) -> some View {
      let row = AgentSetupRowID.client(client)
      let layout = dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
      return paperSetupStep(2, title: "Install in \(client.shortName)") {
        VStack(alignment: .leading, spacing: 8) {
          layout {
            Button("Open in \(client.shortName)") {
              if client == .cursor {
                beginCursorSetup(profileID: selectedSetupProfileID(for: row))
              } else {
                beginVisualStudioCodeSetup(profileID: selectedSetupProfileID(for: row))
              }
            }
            .buttonStyle(AgentSettingsPaperButton(primary: true))
            .disabled(isCursorSetupBlocked)
            .accessibilityIdentifier(
              client == .cursor ? "settings-agents-open-cursor" : "settings-agents-open-vscode"
            )
            .accessibilityHint(
              client == .cursor
                ? "Requests Cursor’s install prompt. Cursor asks before installing; Fleck does not change existing access."
                : "Opens VS Code to review the setup. This does not change note access."
            )
            paperCaption(
              client == .cursor
                ? "Cursor shows the server before installing. Nothing changes until you choose Install."
                : "VS Code asks you to review and trust the server. GitHub Copilot uses it in agent mode."
            )
            .frame(maxWidth: .infinity, alignment: .leading)
          }
          clientSetupStatusCaption(for: client)
          if isClientSetupRunning(client) {
            Button("Cancel setup", role: .cancel) {
              if client == .cursor {
                cancelCursorSetup()
              } else {
                visualStudioCodeSetupTask?.cancel()
              }
            }
            .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: dynamicTypeSize)))
            .buttonStyle(.plain)
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
          }
        }
      }
    }

    private func paperManualSetupStep(hasProfile: Bool) -> some View {
      let values = paperSetupValues(for: .integration(.genericCLI))
      let showsExample = values == nil
      return paperSetupStep(2, title: "Add a local server") {
        VStack(alignment: .leading, spacing: 8) {
          paperCaption(
            "In your AI app on this Mac, open its MCP settings and add a local (stdio) server."
          )
          SettingsPaperSegmentPicker(
            title: "Setup format", selection: $setupFormat,
            options: [(.json, "JSON", 56), (.command, "Command & arguments", 158)]
          )
          .onChange(of: setupFormat) {
            failedCopy = nil
          }
          if setupFormat == .command {
            let commandAction = AgentSetupCopy.exampleCommand
            let argumentsAction = AgentSetupCopy.exampleArguments
            let command = "/path/to/fleck"
            let arguments = ["mcp", "--profile", "<profile-id>"].joined(separator: "\n")
            VStack(alignment: .leading, spacing: 8) {
              if showsExample {
                paperExampleValueRow("Command", content: paperSetupCode(command))
                paperExampleValueRow("Arguments", content: paperSetupArguments(nil))
              } else {
                paperSetupValueRow("Command", content: paperSetupCode(command),
                  copyValue: command, action: commandAction) {
                  command
                }
                paperSetupValueRow("Arguments", content: paperSetupArguments(nil),
                  copyValue: arguments, action: argumentsAction) {
                  arguments
                }
                copyError(for: [commandAction, argumentsAction])
              }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .background(SettingsPaperStyle.chrome(theme), in: RoundedRectangle(cornerRadius: 6))
            .overlay {
              RoundedRectangle(cornerRadius: 6).strokeBorder(AgentSettingsPaper.codeEdge(theme))
            }
          } else {
            let action = AgentSetupCopy.exampleConfiguration
            let example = AgentPaperSetupValues.exampleConfiguration
            paperCodeBlock(example, action: action, isExample: showsExample) { example }
            copyError(for: [action])
          }
        }
      }
    }

    private func paperExampleValueRow<Value: View>(
      _ label: String, content: Value
    ) -> some View {
      let layout = dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        : AnyLayout(HStackLayout(spacing: 10))
      return layout {
        paperText(label, size: 12, weight: .medium)
          .frame(minWidth: dynamicTypeSize.isAccessibilitySize ? 0 : 78, alignment: .leading)
        content
        paperExampleTag()
      }
    }

    private func paperVerifyStep(for row: AgentSetupRowID, hasProfile: Bool) -> some View {
      let serverName = paperSetupValues(for: row)?.serverName ?? "fleck-example"
      return paperSetupStep(3, title: "Check the connection") {
        paperVerifyText(for: row, serverName: serverName)
          .fixedSize(horizontal: false, vertical: true)
          .multilineTextAlignment(.leading)
      }
      .opacity(hasProfile ? 1 : 0.55)
    }

    private func paperVerifyText(for row: AgentSetupRowID, serverName: String) -> Text {
      let pointSize = SettingsPaperStyle.scaled(12, for: dynamicTypeSize)
      let monoSize = SettingsPaperStyle.scaled(11, for: dynamicTypeSize)
      func text(_ value: String) -> Text {
        Text(value)
          .font(uiFont.font(size: pointSize))
          .foregroundColor(SettingsPaperStyle.secondary(theme))
      }
      func mono(_ value: String) -> Text {
        Text(value)
          .font(.system(size: monoSize, design: .monospaced))
          .foregroundColor(SettingsPaperStyle.secondary(theme))
      }
      switch row {
      case .client(.cursor):
        return text("In Cursor Settings → MCP, look for ") + mono(serverName)
          + text(". Fleck lists Cursor as connected after its first request.")
      case .client(.visualStudioCode):
        return text("In Copilot Chat agent mode, open Tools and look for ") + mono(serverName)
          + text(".")
      case .integration(.claudeCode):
        return text("In a new Claude Code session, use ") + mono("/mcp")
          + text(" and look for ") + mono(serverName) + text(".")
      case .integration(.codex):
        return text("In a new Codex session, use ") + mono("/mcp")
          + text(" and look for ") + mono(serverName) + text(".")
      case .integration(.openCode):
        return text("Run ") + mono("opencode mcp list") + text(" and confirm ")
          + mono(serverName) + text(" connects.")
      case .integration(.githubCopilot):
        return text("Run ") + mono("copilot mcp list") + text(", or use ") + mono("/mcp")
          + text(" in a Copilot CLI session, and confirm ") + mono(serverName)
          + text(" connects.")
      case .integration(.antigravity):
        return text("In Antigravity’s MCP Servers section, confirm ") + mono(serverName)
          + text(" connects.")
      case .integration(.genericCLI), .integration(.kimi):
        return text("In your agent’s MCP settings, confirm ") + mono(serverName)
          + text(" connects.")
      }
    }

    private func paperSetupFooter(row: AgentSetupRowID) -> some View {
      let client = row.client
      let showsManual = client != nil && manualSetupClient == client
      let layout = dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        : AnyLayout(HStackLayout(spacing: 10))
      return VStack(alignment: .leading, spacing: 8) {
        SettingsPaperRowSeparator()
        layout {
          paperText(
            client == .cursor
              ? "Cursor didn’t open?"
              : client == .visualStudioCode ? "VS Code didn’t open?" : "Prefer to let your AI app do it?",
            size: 12
          )
          .foregroundStyle(SettingsPaperStyle.groupLabel(theme))
          .frame(maxWidth: .infinity, alignment: .leading)
          paperTextLink(client == nil ? "Copy setup prompt" : "Copy manual config") {
            if let client {
              withAnimation(AppMotion(reduceMotion: reduceMotion).state) {
                manualSetupClient = showsManual ? nil : client
              }
            } else if let integration = row.integration {
              promptSetupTarget = row
              copySetupPrompt(for: integration)
            }
          }
        }
        if showsManual, let client {
          clientManualConfiguration(for: client)
        }
        if promptSetupTarget == row {
          promptSetupStatus
        }
      }
    }

    private func clientManualConfiguration(for client: AgentInstallClient) -> some View {
      let profiles = setupProfiles(for: .client(client))
      let selected = selectedSetupProfileID(for: .client(client))
      let profile = profiles.first { $0.id == selected }
        ?? (profiles.count == 1 ? profiles.first : nil)
      return VStack(alignment: .leading, spacing: 8) {
        if let profile {
          if client == .cursor,
            let configuration = appState.cursorManualConfiguration(profileID: profile.id)
          {
            cursorConfiguration(profile.id, value: configuration)
            paperCaption(
              "In Cursor’s MCP settings, merge the Fleck entry under “mcpServers”. Keep existing entries."
            )
          } else if client == .visualStudioCode,
            let configuration = appState.visualStudioCodeManualConfiguration(profileID: profile.id)
          {
            let action = AgentSetupCopy.visualStudioCodeConfiguration(profile.id)
            paperCodeBlock(configuration, action: action, isExample: false) {
              appState.visualStudioCodeManualConfiguration(profileID: profile.id)
            }
            paperCaption(
              "Merge the Fleck entry under “mcpServers” in Copilot Global. Keep existing entries and review any trust prompts."
            )
            copyError(for: [action])
          } else {
            paperCaption("The configuration is unavailable. Check the selected local profile.")
          }
        } else if !appState.isAgentWorkspaceAvailable {
          paperCaption("The workspace is unavailable. Local setup can’t be prepared right now.")
        } else if !appState.isAgentConnectorInstalled {
          paperCaption(
            appState.isAgentConnectorPreparing
              ? "Preparing the local connector…"
              : "The local connector isn’t ready. Try the install action again."
          )
        } else {
          paperCaption("Create a profile in step 1 to copy its configuration.")
        }
      }
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("settings-agents-cursor-manual-instructions")
    }

    private func paperManagePanel(for row: AgentSetupRowID) -> some View {
      let profiles = managedProfiles(for: row)
      return VStack(alignment: .leading, spacing: 0) {
        ForEach(Array(profiles.enumerated()), id: \.element.id) { index, profile in
          if index > 0 { SettingsPaperRowSeparator() }
          paperProfileManageBlock(profile, showsRevoke: profiles.count > 1)
        }
        if setupStepReveal.contains(row) {
          SettingsPaperRowSeparator()
            .padding(.top, 4)
          paperSetupSteps(for: row)
            .padding(.top, 12)
        }
        SettingsPaperRowSeparator()
          .padding(.top, 4)
        paperManageFooter(row: row, profiles: profiles)
      }
    }

    private func paperProfileManageBlock(
      _ profile: AgentIntegrationProfile, showsRevoke: Bool
    ) -> some View {
      let capabilities = appState.capabilityProfile(profile.id)
      let scope = capabilities.map {
        paperProfileScope($0, hasContact: profile.lastConnectedAt != nil)
      }
      let lastRequest = profile.lastConnectedAt.map {
        $0.formatted(.relative(presentation: .named, unitsStyle: .wide))
      } ?? "No request yet"
      return VStack(alignment: .leading, spacing: 0) {
        paperManageRow("Profile") {
          ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 8) {
              profileIdentity(profile)
              Spacer(minLength: 8)
              if showsRevoke {
                revokeProfileButton(profile)
                  .buttonStyle(AgentSettingsPaperButton(height: 27))
              }
            }
            VStack(alignment: .leading, spacing: 8) {
              profileIdentity(profile)
              if showsRevoke {
                revokeProfileButton(profile)
                  .buttonStyle(AgentSettingsPaperButton(height: 27))
              }
            }
          }
        }
        SettingsPaperRowSeparator()
        paperManageRow("Note access") {
          if let scope {
            ViewThatFits(in: .horizontal) {
              HStack(alignment: .top, spacing: 8) {
                scopeValue(scope)
                Spacer(minLength: 8)
                editCapabilitiesButton(profile)
                  .buttonStyle(AgentSettingsPaperButton(height: 27))
              }
              VStack(alignment: .leading, spacing: 8) {
                scopeValue(scope)
                editCapabilitiesButton(profile)
                  .buttonStyle(AgentSettingsPaperButton(height: 27))
              }
            }
          } else {
            paperCaption("Note access is unavailable for this profile.")
          }
        }
        SettingsPaperRowSeparator()
        paperManageRow("Last request") {
          ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 8) {
              paperManageValue(lastRequest)
              Spacer(minLength: 8)
              agentActivityButton()
            }
            VStack(alignment: .leading, spacing: 8) {
              paperManageValue(lastRequest)
              agentActivityButton()
            }
          }
        }
      }
    }

    private func profileIdentity(_ profile: AgentIntegrationProfile) -> some View {
      VStack(alignment: .leading, spacing: 2) {
        Text(
          "\(AgentProfilesPresentation.title(profile)) · "
            + profile.createdAt.formatted(date: .abbreviated, time: .shortened)
        )
        .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: dynamicTypeSize)))
        .foregroundStyle(SettingsPaperStyle.title(theme))
        if let serverName = serverName(for: profile) {
          Text(serverName)
            .font(.system(size: SettingsPaperStyle.scaled(11, for: dynamicTypeSize), design: .monospaced))
            .foregroundStyle(SettingsPaperStyle.groupLabel(theme))
            .textSelection(.enabled)
        }
      }
      .fixedSize(horizontal: false, vertical: true)
    }

    private func scopeValue(_ scope: (title: String, detail: String, noteCount: Int)) -> some View {
      VStack(alignment: .leading, spacing: 2) {
        Text(scope.title)
          .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: dynamicTypeSize), weight: .medium))
          .foregroundStyle(SettingsPaperStyle.title(theme))
          .accessibilityIdentifier("settings-agents-note-scope")
        Text(scope.detail)
          .font(uiFont.font(size: SettingsPaperStyle.scaled(11, for: dynamicTypeSize)))
          .foregroundStyle(SettingsPaperStyle.groupLabel(theme))
          .fixedSize(horizontal: false, vertical: true)
      }
    }

    private func paperManageRow<Value: View>(
      _ label: String, @ViewBuilder value: () -> Value
    ) -> some View {
      let layout = dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
      return layout {
        Text(label)
          .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: dynamicTypeSize)))
          .foregroundStyle(SettingsPaperStyle.groupLabel(theme))
          .frame(
            width: dynamicTypeSize.isAccessibilitySize ? nil : 92,
            alignment: .leading
          )
        value()
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.vertical, 10)
    }

    private func paperManageValue(_ text: String) -> some View {
      Text(text)
        .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: dynamicTypeSize)))
        .foregroundStyle(SettingsPaperStyle.title(theme))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func agentActivityButton() -> some View {
      Button("Agent Activity") {
        appState.refreshAgentActivity()
        showsAgentActivity = true
      }
      .buttonStyle(AgentSettingsPaperButton(height: 27))
      .accessibilityHint("Opens Agent Activity for this Mac")
    }

    private func paperManageFooter(
      row: AgentSetupRowID, profiles: [AgentIntegrationProfile]
    ) -> some View {
      let layout = dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        : AnyLayout(HStackLayout(spacing: 8))
      let singleProfile = profiles.count == 1 ? profiles.first : nil
      let stepsShown = setupStepReveal.contains(row)
      return layout {
        addButton(for: row, selectForSetup: true, title: "Add another profile")
          .buttonStyle(AgentSettingsPaperButton())
        Button("Copy setup again") {
          withAnimation(AppMotion(reduceMotion: reduceMotion).reveal) {
            if stepsShown {
              setupStepReveal.remove(row)
            } else {
              setupStepReveal.insert(row)
            }
          }
        }
        .buttonStyle(AgentSettingsPaperButton())
        .accessibilityValue(stepsShown ? "Expanded" : "Collapsed")
        Spacer(minLength: 0)
        if let singleProfile {
          revokeProfileButton(singleProfile)
            .buttonStyle(AgentSettingsPaperButton())
        }
      }
      .padding(.vertical, 10)
    }

    private func paperSetupStep<Content: View>(
      _ number: Int, title: String, @ViewBuilder content: () -> Content
    ) -> some View {
      HStack(alignment: .top, spacing: 10) {
        Text("\(number)")
          .font(uiFont.font(size: SettingsPaperStyle.scaled(11, for: dynamicTypeSize), weight: .semibold))
          .foregroundStyle(SettingsPaperStyle.section(theme))
          .frame(width: 20, height: 20)
          .background(Circle().fill(.quaternary))
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 6) {
          Text(title)
            .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: dynamicTypeSize), weight: .semibold))
            .foregroundStyle(SettingsPaperStyle.title(theme))
          content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }

    private func paperCaption(_ text: String) -> some View {
      Text(text)
        .font(uiFont.font(size: SettingsPaperStyle.scaled(11, for: dynamicTypeSize)))
        .foregroundStyle(SettingsPaperStyle.groupLabel(theme))
        .fixedSize(horizontal: false, vertical: true)
        .multilineTextAlignment(.leading)
    }

    private func paperTextLink(_ title: String, action: @escaping () -> Void) -> some View {
      Button(action: action) {
        Text(title)
          .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: dynamicTypeSize), weight: .medium))
          .foregroundStyle(SettingsPaperStyle.section(theme))
          .padding(.horizontal, 4)
          .frame(minHeight: 22)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .fleckHoverFill(in: RoundedRectangle(cornerRadius: 4))
      .accessibilityLabel(title)
    }

    private func paperCodeBlock(
      _ value: String,
      action: AgentSetupCopy,
      isExample: Bool,
      current: @escaping () -> String?
    ) -> some View {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 8) {
          Spacer(minLength: 0)
          if isExample {
            paperExampleTag()
          } else {
            inlineCopyButton(action, value: value, current: current)
          }
        }
        Text(value)
          .font(.system(size: SettingsPaperStyle.scaled(11, for: dynamicTypeSize), design: .monospaced))
          .foregroundStyle(darkSolid ? SettingsPaperStyle.title(theme) : theme.color(.textPrimary))
          .textSelection(.enabled)
          .multilineTextAlignment(.leading)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.horizontal, 9)
      .padding(.vertical, 6)
      .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
      .background(darkSolid ? AgentSettingsPaper.codeFill(theme) : theme.color(.raised),
        in: RoundedRectangle(cornerRadius: 5))
      .overlay {
        RoundedRectangle(cornerRadius: 5)
          .strokeBorder(darkSolid ? AgentSettingsPaper.codeEdge(theme) : theme.color(.border))
          .allowsHitTesting(false)
      }
    }

    private func paperExampleTag() -> some View {
      Text("EXAMPLE")
        .font(uiFont.font(size: SettingsPaperStyle.scaled(9, for: dynamicTypeSize), weight: .semibold))
        .tracking(uiFont.fontName == nil ? 0.8 : 0.3)
        .foregroundStyle(SettingsPaperStyle.groupLabel(theme))
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(SettingsPaperStyle.group(theme), in: Capsule())
        .accessibilityLabel("Example")
    }

    private func inlineCopyButton(
      _ action: AgentSetupCopy, value: String?, current: @escaping () -> String?
    ) -> some View {
      let copied = copiedSetup[action] != nil && value != nil
      let shape = RoundedRectangle(cornerRadius: 4)
      return Button {
        performCopy(action, value: value, current: current)
      } label: {
        HStack(spacing: 4) {
          Image(systemName: copied ? "checkmark" : "doc.on.doc")
            .font(.system(size: 10, weight: .medium))
          Text(copied ? "Copied" : "Copy")
            .font(uiFont.font(size: SettingsPaperStyle.scaled(11, for: dynamicTypeSize), weight: .medium))
        }
        .foregroundStyle(SettingsPaperStyle.secondary(theme))
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .frame(minHeight: 20)
        .contentShape(shape)
      }
      .buttonStyle(.plain)
      .fleckHoverFill(in: shape)
      .contentTransition(.opacity)
      .disabled(value == nil)
      .accessibilityLabel(action.title)
      .accessibilityValue(copied ? "Copied" : "")
    }

    private func performCopy(
      _ action: AgentSetupCopy, value: String?, current: () -> String?
    ) {
      copiedSetup[action] = nil
      failedCopy = nil
      guard let value, current() == value else {
        failedCopy = action
        return
      }
      if copyText(value) {
        showCopied(action)
      } else {
        failedCopy = action
      }
    }

    private func configurationFileName(_ integration: AgentIntegrationKind) -> String {
      switch integration {
      case .openCode: "opencode.json"
      case .antigravity: "mcp_config.json"
      case .githubCopilot: "mcp-config.json"
      case .codex, .claudeCode, .kimi, .genericCLI: "your MCP settings"
      }
    }

    private func configurationCaption(_ integration: AgentIntegrationKind) -> String {
      switch integration {
      case .openCode:
        "Merge under “mcp.servers” in the global ~/.config/opencode/opencode.json or a project file. Keep your other servers."
      case .antigravity:
        "Merge under “mcpServers” in ~/.gemini/config/mcp_config.json, or a workspace .agents/mcp_config.json. Keep your other servers."
      case .githubCopilot:
        "Merge under “mcpServers” in ~/.copilot/mcp-config.json. Keep your other servers."
      case .codex, .claudeCode, .kimi, .genericCLI:
        "Merge this entry into your existing configuration. Keep your other servers."
      }
    }

    private func isClientSetupRunning(_ client: AgentInstallClient) -> Bool {
      client == .cursor ? cursorSetupTask != nil : visualStudioCodeSetupTask != nil
    }

    @ViewBuilder
    private func clientSetupStatusCaption(for client: AgentInstallClient) -> some View {
      let status = client == .cursor ? cursorPresentationStatus : visualStudioCodePresentationStatus
      let notice = CursorSetupNotice(attempt: cursorAttemptID, status: status)
      let message =
        status == .manualFallback && client == .cursor && appState.cursorApplicationUnavailable
        ? "Fleck couldn’t find Cursor on this Mac. Install Cursor and retry, or use the manual config below."
        : status.message(for: client)
      if let message,
        !(client == .cursor && status.isError && expiredCursorNotice == notice)
      {
        let caption = Text(message)
          .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: dynamicTypeSize)))
          .foregroundStyle(
            status.isError ? theme.color(.error) : SettingsPaperStyle.secondary(theme)
          )
          .fixedSize(horizontal: false, vertical: true)
          .multilineTextAlignment(.leading)
        Group {
          if status == .requestSent, client == .cursor {
            caption.accessibilityIdentifier("settings-agents-cursor-request-sent")
          } else if status == .requestSent {
            caption.accessibilityIdentifier("settings-agents-vscode-request-sent")
          } else {
            caption
          }
        }
        .task(id: notice) {
          guard client == .cursor, let delay = notice.expiryDelay else { return }
          do { try await Task.sleep(for: delay) } catch { return }
          guard !Task.isCancelled, cursorAttemptID == notice.attempt,
            cursorPresentationStatus == notice.status
          else { return }
          expiredCursorNotice = notice
        }
      }
    }

    private var cursorPresentationStatus: CursorSetupStatus {
      let status = appState.cursorSetupStatus
      if cursorSetupTask != nil && status.isError { return .preparing }
      guard darkSolid, status == .requestSent else { return status }
      guard let request = appState.cursorInstallRequest,
        activeProfiles.contains(where: request.awaitsContact(from:))
      else { return .idle }
      return .requestSent
    }

    private var visualStudioCodePresentationStatus: AgentInstallSetupStatus {
      let status = appState.visualStudioCodeSetupStatus
      guard status == .requestSent else { return status }
      guard let request = appState.visualStudioCodeInstallRequest,
        activeProfiles.contains(where: request.awaitsContact(from:))
      else { return .idle }
      return .requestSent
    }

    @ViewBuilder
    private var promptSetupStatus: some View {
      if let message = appState.agentConnectionPromptStatus.message ?? promptCopyFeedback {
        Text(message)
          .font(.caption)
          .foregroundStyle(
            appState.agentConnectionPromptStatus.isError ? theme.color(.error) : Color.secondary
          )
          .fixedSize(horizontal: false, vertical: true)
      }
      if promptSetupTask != nil {
        Button("Cancel setup", role: .cancel) {
          promptSetupTask?.cancel()
        }
        .controlSize(.small)
      }
    }

    private var cursorIntegrationRow: some View {
      VStack(alignment: .leading, spacing: 6) {
        SettingsPreferenceRow(
          "Cursor",
          detail:
            "Opens Cursor’s MCP install prompt and installs the local helper if needed. New profiles start with no note access; existing access is shown below and never changed. Cursor asks before installing."
        ) {
          Button("Set up in Cursor…") {
            beginCursorSetup()
          }
          .disabled(isCursorSetupBlocked)
        }
        cursorSetupFeedback
      }
    }

    private var cursorSetupFeedback: some View {
      let status = cursorPresentationStatus
      return VStack(alignment: .leading, spacing: 6) {
        if let message = status.message {
          Text(
            status == .manualFallback && appState.cursorApplicationUnavailable
              ? "Fleck couldn’t find Cursor on this Mac. Use \(AgentIntegrationKind.genericCLI.settingsTitle) or install Cursor and retry."
              : message
          )
          .font(.caption)
          .foregroundStyle(status.isError ? theme.color(.error) : Color.secondary)
          .fixedSize(horizontal: false, vertical: true)
          .multilineTextAlignment(.leading)
        }
        if cursorSetupTask != nil {
          Button("Cancel setup", role: .cancel) {
            cancelCursorSetup()
          }
          .controlSize(.small)
        }
      }
    }

    private func beginCursorSetup(
      profileID: UUID? = nil,
      expectedCapabilities: AgentProfileCapabilities? = nil
    ) {
      guard !isCursorSetupBlocked else { return }
      cursorAttemptID = UUID()
      if let profileID { setupProfileIDs[.client(.cursor)] = profileID }
      cursorSetupTask = Task {
        await appState.setUpCursor(
          profileID: profileID,
          expectedCapabilities: expectedCapabilities
        )
        cursorSetupTask = nil
      }
    }

    private func beginVisualStudioCodeSetup(
      profileID: UUID? = nil,
      expectedCapabilities: AgentProfileCapabilities? = nil
    ) {
      guard !isCursorSetupBlocked else { return }
      visualStudioCodeSetupTask = Task {
        defer { visualStudioCodeSetupTask = nil }
        await appState.setUpVisualStudioCode(
          profileID: profileID, expectedCapabilities: expectedCapabilities
        )
      }
    }

    private var visualStudioCodeSetupFeedback: some View {
      let status = visualStudioCodePresentationStatus
      return VStack(alignment: .leading, spacing: 8) {
        if let message = status.message(for: .visualStudioCode) {
          paperText(message, size: 12)
            .foregroundStyle(status.isError ? theme.color(.error) : SettingsPaperStyle.secondary(theme))
        }
      }
    }

    private func cancelCursorSetup() {
      cursorSetupTask?.cancel()
    }

    private func integrationRow(_ integration: AgentIntegrationKind) -> some View {
      SettingsPreferenceRow(integration.settingsTitle, detail: integration.description) {
        integrationActions {
          connectionPromptButton(for: integration)
          if integration != .genericCLI { addButton(for: integration) }
        }
      }
      .accessibilityElement(children: .contain)
      .settingsSearchAnchor(.agentIntegration(integration), request: searchRequest)
    }

    private func copySetupPrompt(
      for integration: AgentIntegrationKind,
      profileID: UUID? = nil,
      expectedCapabilities: AgentProfileCapabilities? = nil,
      manual: Bool = false
    ) {
      guard !isCursorSetupBlocked else { return }
      if manual { expandedProvider = .integration(.genericCLI) }
      promptCopyFeedback = nil
      failedCopy = nil
      promptSetupTask = Task {
        defer { promptSetupTask = nil }
        guard let prompt = await appState.prepareAgentConnectionPrompt(
          for: integration,
          profileID: profileID,
          expectedCapabilities: expectedCapabilities
        ), !Task.isCancelled else { return }
        if copyText(prompt) {
          showCopied(.prompt(integration, profileID, manual: manual))
          promptCopyFeedback =
            "Prompt copied. Paste it into your agent and approve its setup changes. New profiles have no note access; use Edit Capabilities in the profile’s Manage panel to share notes."
        } else {
          promptCopyFeedback = "Could not copy the prompt. Try copying it again."
        }
      }
    }

    private func connectionPromptButton(
      for integration: AgentIntegrationKind,
      profileID: UUID? = nil,
      expectedCapabilities: AgentProfileCapabilities? = nil,
      manual: Bool = false
    ) -> some View {
      let action = AgentSetupCopy.prompt(integration, profileID, manual: manual)
      let copied = copiedSetup[action] != nil
      return Button {
        copySetupPrompt(
          for: integration,
          profileID: profileID,
          expectedCapabilities: expectedCapabilities,
          manual: manual
        )
      } label: {
        ZStack {
          Text("Copy setup prompt").hidden()
          Text(copied ? "Copied" : "Copy setup prompt")
        }
      }
      .contentTransition(.opacity)
      .disabled(isCursorSetupBlocked)
      .accessibilityLabel("Copy \(integration == .genericCLI ? "other agent" : integration.displayName) setup prompt")
      .accessibilityValue(copied ? "Copied" : "")
      .accessibilityHint("Prepares the local connector if needed and copies instructions for your AI. Does not change the agent’s configuration or note access.")
    }

    private func addProfileButton(
      named profileName: String, for row: AgentSetupRowID, selectForSetup: Bool, title: String
    ) -> some View {
      Button(title) {
        guard !isCursorSetupBlocked else { return }
        manualProfileTask = Task {
          defer { manualProfileTask = nil }
          let profile = await appState.addAgentProfile(named: profileName)
          if selectForSetup && !Task.isCancelled, let profile {
            selectSetupProfile(profile.id, for: row)
          }
        }
      }
      .disabled(isCursorSetupBlocked || !appState.isAgentWorkspaceAvailable || !appState.isAgentConnectorInstalled)
    }

    private func addButton(
      for integration: AgentIntegrationKind, selectForSetup: Bool = false, title: String? = nil
    ) -> some View {
      addProfileButton(
        named: integration.displayName,
        for: .integration(integration),
        selectForSetup: selectForSetup,
        title: title ?? integration.addButtonTitle
      )
    }

    private func addButton(
      for row: AgentSetupRowID, selectForSetup: Bool = false, title: String? = nil
    ) -> some View {
      addProfileButton(
        named: providerProfileName(row),
        for: row,
        selectForSetup: selectForSetup,
        title: title ?? defaultAddButtonTitle(row)
      )
    }

    private var connectedProfiles: some View {
      VStack(alignment: .leading, spacing: darkSolid ? 9 : 8) {
        if !darkSolid {
          Text("Connected Profiles")
            .font(.headline)
          Text(
            "Profiles can be prepared before a client accepts an install prompt. Times below reflect only connections Fleck has recorded."
          )
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        }
        let profiles = activeProfiles
        if profiles.isEmpty {
          Text("Choose an agent above to get started. The local connector is prepared automatically.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .settingsPaperCard()
        } else {
          ForEach(profiles) { profile in
            connectedProfile(profile).settingsPaperCard()
          }
        }
      }
      .accessibilityElement(children: .contain)
      .settingsSearchAnchor(.agentsConnectedProfiles, request: searchRequest)
    }

    private func paperText(_ text: String, size: CGFloat, weight: Font.Weight = .regular) -> some View {
      Text(text)
        .font(uiFont.font(size: SettingsPaperStyle.scaled(size, for: dynamicTypeSize), weight: weight))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func connectedProfile(_ profile: AgentIntegrationProfile) -> some View {
      SettingsPreferenceRow(AgentProfilesPresentation.title(profile), detail: lastConnection(profile)) {
        VStack(alignment: .trailing, spacing: 7) {
          revokeProfileButton(profile)
          if let capabilities = appState.capabilityProfile(profile.id) {
            let summary = AgentCapabilityPresentation.profileSummary(
              for: capabilities,
              isActive: true,
              workspace: appState.workspace,
              unassignedLegacyNoteIDs: appState.agentCapabilityState.unassignedLegacyNoteIDs
            )
            VStack(alignment: .trailing, spacing: 4) {
              Text(summary.scopeSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityLabel(summary.accessibilityLabel)
              cursorProfileActions(profile, capabilities: capabilities)
              visualStudioCodeProfileActions(profile, capabilities: capabilities)
              editCapabilitiesButton(profile)
              if let integration = AgentIntegrationKind(rawValue: profile.displayName) {
                connectionPromptButton(
                  for: integration,
                  profileID: profile.id,
                  expectedCapabilities: capabilities
                )
              }
            }
          }
          profileSnippet(profile)
        }
      }
    }

    private var setupInstructions: some View {
      VStack(alignment: .leading, spacing: 10) {
        Text("Set up a local integration")
          .font(.headline)
        Text("Connect a local tool and grant only the access it needs.")
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        setupStep(
          number: 1,
          title: "Add an integration",
          detail: "Choose one of the available integrations above."
        )
        setupStep(
          number: 2,
          title: "Use the generated local snippet",
          detail: "Copy the snippet and grant only the note capabilities you need."
        )
        Text(AgentEventOwnerPresentation.chatGPTConnectionDescription)
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .settingsSearchAnchor(.agentsSetup, request: searchRequest)
    }

    private func setupStep(number: Int, title: String, detail: String) -> some View {
      HStack(alignment: .top, spacing: 10) {
        Text("\(number)")
          .font(.caption.weight(.semibold))
          .frame(width: 20, height: 20)
          .background(Circle().fill(.quaternary))
        VStack(alignment: .leading, spacing: 2) {
          Text(title).font(.callout.weight(.medium))
          Text(detail)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }

    private func paperProfileScope(
      _ capabilities: AgentProfileCapabilities,
      hasContact: Bool
    ) -> (title: String, detail: String, noteCount: Int) {
      guard appState.isAgentWorkspaceAvailable else {
        return ("Unavailable", "Note access can’t be verified while the workspace is unavailable.", 0)
      }
      let workspace = appState.workspace
      let authorization = AgentCapabilityPolicy.authorizationSnapshot(for: capabilities, workspace: workspace)
      let privateNoteIDs = Set(workspace.notes.compactMap { note -> UUID? in
        let excluded = appState.agentPrivateNoteIDs.contains(note.id)
          || note.folderID.map { appState.agentPrivateFolderIDs.contains($0) } == true
        return excluded ? note.id : nil
      })
      let readable = authorization.availableCapabilities.contains(.readNotes)
        ? authorization.readableNoteIDs : []
      let writable = authorization.availableCapabilities.contains(.writeNotes)
        ? authorization.writableNoteIDs : []
      let affected = readable.union(writable)
      let noteCount = affected.subtracting(privateNoteIDs).count
      let readOnly = readable.subtracting(writable).subtracting(privateNoteIDs).count
      let writeOnly = writable.subtracting(readable).subtracting(privateNoteIDs).count
      let readWrite = readable.intersection(writable).subtracting(privateNoteIDs).count
      guard noteCount > 0 else {
        if !affected.isEmpty {
          return ("None", "Global privacy excludes the notes granted to this profile.", 0)
        }
        if !authorization.readableNoteIDs.isEmpty {
          return ("None", "No note reading or writing tools are enabled for this profile.", 0)
        }
        return (
          "None",
          hasContact
            ? "Connecting doesn’t grant access to any notes."
            : capabilities.grants.isEmpty
              ? "No notes have been granted to this profile."
              : "No current notes are in scope for this profile.",
          0
        )
      }
      let counts = [
        readOnly > 0 ? "\(readOnly) read only" : nil,
        writeOnly > 0 ? "\(writeOnly) write only" : nil,
        readWrite > 0 ? "\(readWrite) read & write" : nil,
      ].compactMap { $0 }.joined(separator: " · ")
      let title = readWrite > 0 || (readOnly > 0 && writeOnly > 0)
        ? "Read + write" : writeOnly > 0 ? "Write only" : "Read only"
      return ("\(title) · \(noteCount == 1 ? "1 note" : "\(noteCount) notes")", counts, noteCount)
    }

    private func noteCount(for profile: AgentIntegrationProfile) -> Int {
      guard let capabilities = appState.capabilityProfile(profile.id) else { return 0 }
      return paperProfileScope(
        capabilities, hasContact: profile.lastConnectedAt != nil
      ).noteCount
    }

    private func serverName(for profile: AgentIntegrationProfile) -> String? {
      guard let helper = try? AgentBridgeInstaller.live().installedHelperURL else { return nil }
      return AgentPaperSetupValues(
        setup: AgentClientSetup(installedHelperURL: helper, profileID: profile.id)
      )?.serverName
    }

    private func editCapabilitiesButton(_ profile: AgentIntegrationProfile) -> some View {
      Button("Edit Capabilities") { profileForCapabilities = profile }
        .accessibilityIdentifier("settings-agents-edit-capabilities")
    }

    private func revokeProfileButton(_ profile: AgentIntegrationProfile) -> some View {
      Button("Revoke", role: .destructive) {
        profilePendingRevocation = profile
      }
      .accessibilityHint("Revokes this local integration profile")
    }

    @ViewBuilder
    private func cursorProfileActions(
      _ profile: AgentIntegrationProfile,
      capabilities: AgentProfileCapabilities
    ) -> some View {
      if profile.displayName == "Cursor" {
        if let configuration = appState.cursorManualConfiguration(profileID: profile.id) {
          if darkSolid {
            cursorConfiguration(profile.id, value: configuration)
          } else {
            Button("Copy Cursor JSON") {
              _ = copyText(configuration)
            }
            Text("Merge this entry under “mcpServers” in Cursor’s existing config; preserve unrelated entries.")
              .font(.caption)
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 8) { cursorProfileButtons(profile, capabilities: capabilities) }
          VStack(alignment: .leading, spacing: 8) { cursorProfileButtons(profile, capabilities: capabilities) }
        }
      }
    }

    @ViewBuilder
    private func cursorProfileButtons(
      _ profile: AgentIntegrationProfile,
      capabilities: AgentProfileCapabilities
    ) -> some View {
      Button("Open in Cursor…") {
        beginCursorSetup(profileID: profile.id, expectedCapabilities: capabilities)
      }
      .disabled(isCursorSetupBlocked)
      .accessibilityHint(
        "Requests Cursor's install prompt using this profile's displayed access scope without changing its grants"
      )
      if darkSolid { revokeProfileButton(profile) }
    }

    @ViewBuilder
    private func profileSnippet(_ profile: AgentIntegrationProfile) -> some View {
      if profile.displayName != "Cursor",
        profile.displayName != AgentInstallClient.visualStudioCode.rawValue || !darkSolid,
        let snippet = appState.agentSetupSnippet(profileID: profile.id)
      {
        let action = AgentSetupCopy.profileSnippet(profile.id)
        VStack(alignment: .leading, spacing: 4) {
          paperSetupActionRow("Local setup") {
            setupCopyButton(action, value: snippet, width: 132) {
              appState.agentSetupSnippet(profileID: profile.id)
            }
          }
          paperSetupCode(snippet)
          copyError(for: [action])
          if profile.displayName == AgentIntegrationKind.genericCLI.rawValue,
            let configuration = paperSetupValues(for: .genericCLI, profileID: profile.id)?.configuration
          {
            let configurationAction = AgentSetupCopy.configuration(profile.id)
            paperSetupActionRow("JSON for this local profile") {
              setupCopyButton(configurationAction, value: configuration, width: 132) {
                paperSetupValues(for: .genericCLI, profileID: profile.id)?.configuration
              }
            }
            copyError(for: [configurationAction])
          }
          if let integration = AgentIntegrationKind(rawValue: profile.displayName),
            integration.configurationPlacement != nil,
            let configuration = paperSetupValues(
              for: integration, profileID: profile.id
            )?.configuration(for: integration)
          {
            let configurationAction = AgentSetupCopy.configuration(profile.id)
            paperSetupActionRow("\(integration.displayName) configuration for this profile") {
              setupCopyButton(configurationAction, value: configuration, width: 132) {
                paperSetupValues(for: integration, profileID: profile.id)?
                  .configuration(for: integration)
              }
            }
            paperSetupCode(configuration)
            copyError(for: [configurationAction])
          }
        }
      }
    }

    @ViewBuilder
    private func visualStudioCodeProfileActions(
      _ profile: AgentIntegrationProfile,
      capabilities: AgentProfileCapabilities
    ) -> some View {
      if profile.displayName == AgentInstallClient.visualStudioCode.rawValue {
        Button("Open in VS Code…") {
          beginVisualStudioCodeSetup(profileID: profile.id, expectedCapabilities: capabilities)
        }
        .disabled(isCursorSetupBlocked)
        .accessibilityHint("Requests setup with this profile’s displayed access. It does not change grants.")
        if let configuration = appState.visualStudioCodeManualConfiguration(profileID: profile.id) {
          let action = AgentSetupCopy.visualStudioCodeConfiguration(profile.id)
          paperSetupActionRow("Merge the Fleck entry under “mcpServers” in Copilot Global. Keep existing entries and review any trust prompts.") {
            setupCopyButton(action, value: configuration, width: 132) {
              appState.visualStudioCodeManualConfiguration(profileID: profile.id)
            }
          }
          paperSetupCode(configuration)
          copyError(for: [action])
        }
      }
    }

    private func cursorConfiguration(_ profileID: UUID, value: String) -> some View {
      let action = AgentSetupCopy.cursorConfiguration(profileID)
      return VStack(alignment: .leading, spacing: 6) {
        paperCodeBlock(value, action: action, isExample: false) {
          appState.cursorManualConfiguration(profileID: profileID)
        }
        copyError(for: [action])
      }
    }

    private var isCursorSetupBlocked: Bool {
      cursorSetupTask != nil
        || visualStudioCodeSetupTask != nil
        || promptSetupTask != nil
        || manualProfileTask != nil
        || appState.agentConnectionPromptStatus == .preparing
        || appState.cursorSetupStatus.isInProgress
        || appState.visualStudioCodeSetupStatus.isInProgress
        || !appState.isAgentWorkspaceAvailable
    }

    private func setupSelection(
      for row: AgentSetupRowID, profiles: [AgentIntegrationProfile]
    ) -> Binding<UUID?> {
      Binding(
        get: { selectedSetupProfileID(for: row, profiles: profiles) },
        set: { selectSetupProfile($0, for: row) }
      )
    }

    private func selectedSetupProfileID(
      for row: AgentSetupRowID, profiles: [AgentIntegrationProfile]? = nil
    ) -> UUID? {
      let candidates = profiles ?? setupProfiles(for: row)
      if let id = setupProfileIDs[row], candidates.contains(where: { $0.id == id }) {
        return id
      }
      return candidates.count == 1 ? candidates.first?.id : nil
    }

    private func selectSetupProfile(_ id: UUID?, for row: AgentSetupRowID) {
      setupProfileIDs[row] = id
      copiedSetup.removeAll()
      failedCopy = nil
    }

    private func paperSetupValues(for row: AgentSetupRowID) -> AgentPaperSetupValues? {
      guard
        appState.isAgentConnectorInstalled, appState.isAgentWorkspaceAvailable,
        let id = selectedSetupProfileID(for: row),
        let helper = try? AgentBridgeInstaller.live().installedHelperURL
      else { return nil }
      return AgentPaperSetupValues(setup: AgentClientSetup(installedHelperURL: helper, profileID: id))
    }

    private func paperSetupValues(
      for integration: AgentIntegrationKind, profileID: UUID? = nil
    ) -> AgentPaperSetupValues? {
      guard
        appState.isAgentConnectorInstalled, appState.isAgentWorkspaceAvailable,
        let id = profileID ?? setupProfileIDs[.integration(integration)],
        setupProfiles(for: .integration(integration)).contains(where: { $0.id == id }),
        let helper = try? AgentBridgeInstaller.live().installedHelperURL
      else { return nil }
      return AgentPaperSetupValues(setup: AgentClientSetup(installedHelperURL: helper, profileID: id))
    }

    private func currentConfiguration(
      for integration: AgentIntegrationKind,
      action: AgentSetupCopy
    ) -> String? {
      let values = paperSetupValues(for: .integration(integration))
      switch action {
      case .configuration:
        return values?.configuration(for: integration)
      case .configurationExample:
        return values == nil
          ? AgentPaperSetupValues.exampleConfiguration(for: integration) : nil
      default:
        return nil
      }
    }

    private func paperSetupActionRow<Accessory: View>(
      _ detail: String, @ViewBuilder accessory: () -> Accessory
    ) -> some View {
      let layout = dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        : AnyLayout(HStackLayout(spacing: 10))
      return layout {
        paperText(detail, size: 12)
          .multilineTextAlignment(.leading)
          .foregroundStyle(darkSolid ? SettingsPaperStyle.secondary(theme) : theme.color(.textSecondary))
          .frame(maxWidth: .infinity, alignment: .leading)
        accessory()
      }
    }

    private func paperSetupValueRow<Value: View>(
      _ label: String, content: Value, copyValue: String?, action: AgentSetupCopy, current: @escaping () -> String?
    ) -> some View {
      let layout = dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        : AnyLayout(HStackLayout(spacing: 10))
      return layout {
        paperText(label, size: 12, weight: .medium)
          .frame(minWidth: dynamicTypeSize.isAccessibilitySize ? 0 : 78, alignment: .leading)
        content
        setupCopyButton(action, value: copyValue, current: current)
      }
    }

    private func paperSetupArguments(_ arguments: [String]?) -> some View {
      let arguments = arguments ?? ["mcp", "--profile", "<profile-id>"]
      let layout = dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        : AnyLayout(HStackLayout(spacing: 4))
      return layout {
        ForEach(Array(arguments.enumerated()), id: \.offset) { index, argument in
          Text("\(index + 1) \(argument)")
            .font(.system(size: SettingsPaperStyle.scaled(11, for: dynamicTypeSize), design: .monospaced))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .background(SettingsPaperStyle.group(theme), in: RoundedRectangle(cornerRadius: 3))
        }
      }
      .accessibilityElement(children: .contain)
      .textSelection(.enabled)
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
      .background(SettingsPaperStyle.window(theme), in: RoundedRectangle(cornerRadius: 5))
      .overlay {
        RoundedRectangle(cornerRadius: 5).strokeBorder(SettingsPaperStyle.groupEdge(theme))
          .allowsHitTesting(false)
      }
    }

    private func paperSetupCode(_ value: String) -> some View {
      Text(value)
        .font(.system(size: SettingsPaperStyle.scaled(11, for: dynamicTypeSize), design: .monospaced))
        .foregroundStyle(darkSolid ? SettingsPaperStyle.title(theme) : theme.color(.textPrimary))
        .textSelection(.enabled)
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
        .background(darkSolid ? AgentSettingsPaper.codeFill(theme) : theme.color(.raised),
          in: RoundedRectangle(cornerRadius: 5))
        .overlay {
          RoundedRectangle(cornerRadius: 5)
            .strokeBorder(darkSolid ? AgentSettingsPaper.codeEdge(theme) : theme.color(.border))
            .allowsHitTesting(false)
        }
    }

    private func setupCopyButton(
      _ action: AgentSetupCopy, value: String?, width: CGFloat = 118, current: @escaping () -> String?
    ) -> some View {
      let copied = copiedSetup[action] != nil && value != nil
      return Button {
        performCopy(action, value: value, current: current)
      } label: {
        ZStack {
          Text(action.title).hidden()
          Text(copied ? "Copied" : action.title)
        }
      }
      .buttonStyle(AgentSettingsPaperButton(width: width))
      .contentTransition(.opacity)
      .disabled(value == nil)
      .accessibilityLabel(action.title)
      .accessibilityValue(copied ? "Copied" : "")
    }

    private func showCopied(_ action: AgentSetupCopy) {
      let id = UUID()
      let animation: Animation? = reduceMotion ? nil : .easeInOut(duration: 0.1)
      withAnimation(animation) { copiedSetup[action] = id }
      Task {
        do { try await Task.sleep(for: .seconds(1.5)) } catch { return }
        guard copiedSetup[action] == id else { return }
        withAnimation(animation) { copiedSetup[action] = nil }
      }
    }

    @ViewBuilder
    private func copyError(for actions: [AgentSetupCopy]) -> some View {
      if let failedCopy, actions.contains(failedCopy) {
        paperText("Could not copy the setup. Check the local profile and try again.", size: 12)
          .foregroundStyle(theme.color(.error))
      }
    }

    private func lastConnection(_ profile: AgentIntegrationProfile) -> String {
      guard let date = profile.lastConnectedAt else { return "Never connected" }
      return "Last connected \(date.formatted(date: .abbreviated, time: .shortened))"
    }
  }

  private struct AgentProviderDisclosure: View {
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var isFocused: Bool

    let title: String
    let isExpanded: Bool
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
      let shape = RoundedRectangle(cornerRadius: 6)
      Button(action: action) {
        HStack(spacing: 5) {
          Text(title)
            .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize), weight: .medium))
          Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
            .font(.system(size: 8, weight: .semibold))
            .accessibilityHidden(true)
        }
        .foregroundStyle(
          isExpanded ? SettingsPaperStyle.title(theme) : SettingsPaperStyle.secondary(theme)
        )
        .padding(.horizontal, 8)
        .frame(minHeight: 26)
        .contentShape(shape)
      }
      .buttonStyle(.plain)
      .fleckHoverFill(in: shape)
      .background {
        if isFocused {
          shape.fill(Color.primary.opacity(theme.increasedContrast ? 0.18 : 0.08))
        }
      }
      .fleckNeutralControlOutline(isFocused: isFocused, cornerRadius: 6)
      .focused($isFocused)
      .focusEffectDisabled()
      .accessibilityLabel(accessibilityLabel)
      .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
    }
  }
#endif
