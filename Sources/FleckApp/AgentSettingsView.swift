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

  enum AgentConnectorPresentation {
    enum Action: Equatable {
      case install
      case refresh
    }

    static let sectionTitle = "Agent Connector"
    static let installTitle = "Install Agent Connector"
    static let refreshTitle = "Refresh Status"
    static let explanation =
      "A local helper lets authorized tools use only explicitly shared notes. It opens no network listener."

    static func primaryActionTitle(installed: Bool) -> String {
      installed ? refreshTitle : installTitle
    }

    static func action(installed: Bool) -> Action {
      installed ? .refresh : .install
    }

    static func canAddIntegration(
      workspaceAvailable: Bool,
      connectorInstalled: Bool
    ) -> Bool {
      workspaceAvailable && connectorInstalled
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

  struct AgentSettingsView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.settingsSearchRequest) private var searchRequest
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckChromeAppearance) private var chromeAppearance
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FleckReduceMotion private var reduceMotion
    @Environment(\.fleckUIFont) private var uiFont
    @State private var showsClearConfirmation = false
    @State private var showsAgentActivity = false
    @State private var cursorSetupTask: Task<Void, Never>?
    @State private var cursorAttemptID = UUID()
    @State private var expiredCursorNotice: CursorSetupNotice?
    @State private var visualStudioCodeSetupTask: Task<Void, Never>?
    @State private var promptSetupTask: Task<Void, Never>?
    @State private var manualProfileTask: Task<Void, Never>?
    @State private var promptCopyFeedback: String?
    @State private var promptStartedInManualSetup = false
    @State private var profileForCapabilities: AgentIntegrationProfile?
    @State private var isActivityExpanded = false
    @State private var isAccessExpanded = false
    @State private var isEventsExpanded = false
    @State private var manualSetupExpansion: Bool?
    @State private var showsCursorManualSetup = false
    @State private var cursorManualProfileID: UUID?
    @State private var expandedProvider: AgentIntegrationKind?
    @State private var expandedProfileIDs: Set<UUID> = []
    @State private var setupProfileIDs: [AgentIntegrationKind: UUID] = [:]
    @State private var setupFormat: AgentManualSetupFormat = .command
    @State private var copiedSetup: [AgentSetupCopy: UUID] = [:]
    @State private var failedCopy: AgentSetupCopy?
    @State private var profilePendingRevocation: AgentIntegrationProfile?
    @State private var subscriptionPendingRemoval: AgentEventOwnerSummary?
    @State private var ownerConsentSelection = AgentEventOwnerConsentSelection()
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
            description: "Fleck only shares the notes you choose.",
            searchRequest: searchRequest
          )
          .frame(minHeight: 55, alignment: .topLeading)
          paperConnectionProviders
          paperManualSetup
          if showsProfilesBeforeManualSetup { connectedProfiles }
          if !showsPromptStatusInManualSetup { promptSetupStatus }
          agentCleanupFeedback
        } else {
          connectorStatus
          availableIntegrations
          connectedProfiles
          setupInstructions
          agentManagementControls
        }
      }
      .onChange(of: searchRequest?.id, initial: true) { _, _ in
        revealSearchTarget()
      }
      .onChange(of: appState.cursorSetupStatus, initial: true) { _, status in
        guard darkSolid, status == .manualFallback || status == .profileSelectionRequired else { return }
        expandedProfileIDs.formUnion(AgentProfilesPresentation.active(appState.agentProfiles)
          .filter { $0.displayName == "Cursor" }.map(\.id))
      }
      .onChange(of: appState.visualStudioCodeSetupStatus, initial: true) { _, status in
        guard darkSolid, status == .manualFallback || status == .profileSelectionRequired else { return }
        expandedProfileIDs.formUnion(activeProfiles
          .filter { $0.displayName == AgentInstallClient.visualStudioCode.rawValue }.map(\.id))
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
      .confirmationDialog(
        "Remove event subscription?",
        isPresented: Binding(
          get: { subscriptionPendingRemoval != nil },
          set: { if !$0 { subscriptionPendingRemoval = nil } }
        )
      ) {
        Button("Remove", role: .destructive) {
          guard let subscription = subscriptionPendingRemoval else { return }
          subscriptionPendingRemoval = nil
          ownerConsentSelection.setAutomaticRenewal(false, for: subscription)
          Task {
            await appState.removeAgentEventMonitoringSubscription(
              subscriptionID: subscription.id
            )
          }
        }
        Button("Cancel", role: .cancel) {
          subscriptionPendingRemoval = nil
        }
      } message: {
        Text(AgentEventOwnerPresentation.removalConfirmationDescription)
      }
    }

    @ViewBuilder
    private var agentManagementControls: some View {
      if darkSolid {
        DisclosureGroup("Event subscriptions", isExpanded: $isEventsExpanded) {
          eventSubscriptions.padding(.vertical, 4)
        }
        .disclosureGroupStyle(AgentSettingsPaperDisclosure())
      } else {
        eventSubscriptions
      }
      globalPrivacyControls
      VStack(alignment: .leading, spacing: darkSolid ? 11 : 4) {
        DisclosureGroup("Activity", isExpanded: $isActivityExpanded) {
          VStack(alignment: .leading, spacing: 8) {
            SettingsPreferenceRow(
              "Show agent update banners",
              detail: "Show banners for future agent changes. Turning this on does not replay earlier changes; Agent Activity remains available."
            ) {
              Toggle(
                isOn: Binding(
                  get: { appState.preferences.showAgentUpdateBanners },
                  set: { enabled in
                    appState.updatePreferences { $0.showAgentUpdateBanners = enabled }
                  }
                )
              ) { EmptyView() }
              .labelsHidden()
              .toggleStyle(.switch)
              .controlSize(.small)
              .tint(SettingsPaperStyle.switchTint(theme))
              .accessibilityLabel("Show agent update banners")
            }
            .settingsSearchAnchor(.agentsUpdateBanners, request: searchRequest)
            Text("Review changes made by authorized local integrations.")
              .font(.caption)
              .foregroundStyle(.secondary)
            Button("Open Agent Activity") {
              showsAgentActivity = true
            }
            .settingsSearchAnchor(.agentsOpenActivity, request: searchRequest)
            .sheet(isPresented: $showsAgentActivity) {
              AgentActivityView(
                onOpenNote: { noteID in
                  appState.select(noteID, countsAsOpen: true)
                  showsAgentActivity = false
                },
                onDismiss: { showsAgentActivity = false }
              )
              .environmentObject(appState)
              .frame(minWidth: 520, minHeight: 380)
            }
            Button("Clear Activity", role: .destructive) {
              showsClearConfirmation = true
            }
            .settingsSearchAnchor(.agentsClearActivity, request: searchRequest)
            .confirmationDialog("Clear Agent Activity?", isPresented: $showsClearConfirmation) {
              Button("Clear Activity", role: .destructive) {
                appState.clearAgentActivity()
              }
              Button("Cancel", role: .cancel) {}
            }
          }
          .padding(.top, 4)
          .accessibilityIdentifier("settings-agents-activity-content")
          .background(SettingsSearchProbe(identifier: "settings-agents-activity-content"))
        }
        .agentPaperDisclosure(darkSolid)
        .settingsSearchAnchor(.agentsActivity, request: searchRequest)
        DisclosureGroup("Access", isExpanded: $isAccessExpanded) {
          Text(
            "Only notes with explicit capability grants can be read or edited by authorized integrations. This protects against cooperative tools, not malicious software already running as your macOS user."
          )
          .font(.caption)
          .foregroundStyle(.secondary)
          .padding(.top, 4)
          .accessibilityIdentifier("settings-agents-access-content")
          .background(SettingsSearchProbe(identifier: "settings-agents-access-content"))
        }
        .agentPaperDisclosure(darkSolid)
        .settingsSearchAnchor(.agentsAccess, request: searchRequest)
      }
      if darkSolid {
        paperText("New profiles have no note access until you grant it.", size: 11)
          .foregroundStyle(SettingsPaperStyle.groupLabel(theme))
          .frame(minHeight: 16, alignment: .leading)
        paperText(AgentEventOwnerPresentation.chatGPTConnectionDescription, size: 12)
          .foregroundStyle(SettingsPaperStyle.secondary(theme))
      }
    }

    private func revealSearchTarget() {
      switch searchRequest?.anchor {
      case .agentsActivity, .agentsUpdateBanners, .agentsOpenActivity, .agentsClearActivity:
        isActivityExpanded = true
        if darkSolid { manualSetupExpansion = true }
      case .agentsAccess:
        isAccessExpanded = true
        if darkSolid { manualSetupExpansion = true }
      case .agentIntegration(.claudeCode):
        if darkSolid { expandedProvider = .claudeCode }
      case .agentIntegration(.codex):
        if darkSolid { expandedProvider = .codex }
      case .agentsSetup, .agentsConnector, .agentIntegration(.genericCLI), .agentIntegration(.kimi):
        if darkSolid { manualSetupExpansion = true }
      case .agentsConnectedProfiles:
        if darkSolid && !showsProfilesBeforeManualSetup { manualSetupExpansion = true }
      default:
        break
      }
    }

    private var connectorStatus: some View {
      VStack(alignment: .leading, spacing: darkSolid ? 9 : 6) {
        if darkSolid {
          paperGroupLabel("Local connector")
          paperRow(height: 61, title: AgentConnectorPresentation.sectionTitle,
            detail: "Connect authorized integrations to Fleck.") {
            HStack(spacing: 10) {
              paperText(connectorStatusTitle, size: 11)
                .foregroundStyle(SettingsPaperStyle.secondary(theme))
              connectorButton.buttonStyle(AgentSettingsPaperButton(height: 27))
            }
          }
          .settingsPaperCard()
          .help(AgentConnectorPresentation.explanation)
        } else {
          SettingsPreferenceRow(
            AgentConnectorPresentation.sectionTitle,
            detail: AgentConnectorPresentation.explanation
          ) {
            integrationActions {
              Text(connectorStatusTitle).font(.caption.weight(.medium))
              connectorButton.buttonStyle(.borderedProminent)
            }
          }
          .settingsPaperCard()
        }
        if !darkSolid { agentCleanupFeedback }
      }
      .task {
        await appState.refreshAgentConnectorStatus()
      }
      .accessibilityElement(children: .contain)
      .settingsSearchAnchor(.agentsConnector, request: searchRequest)
    }

    @ViewBuilder
    private var agentCleanupFeedback: some View {
      if let error = appState.agentCleanupError {
        Text(error)
          .font(.caption)
          .foregroundStyle(theme.color(.error))
      }
    }

    private var connectorStatusTitle: String {
      appState.isAgentConnectorInstalled ? "Installed" : "Not Installed"
    }

    private var connectorButton: some View {
      let title = AgentConnectorPresentation.primaryActionTitle(
        installed: appState.isAgentConnectorInstalled
      )
      return Button(title) {
        Task {
          switch AgentConnectorPresentation.action(installed: appState.isAgentConnectorInstalled) {
          case .install:
            await appState.installAgentBridge()
          case .refresh:
            await appState.refreshAgentConnectorStatus()
          }
        }
      }
      .accessibilityHint(
        appState.isAgentConnectorInstalled
          ? "Checks the local connector installation status"
          : "Installs the local connector used by authorized integrations"
      )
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
          ForEach(AgentIntegrationKind.allCases) { integration in
            SettingsPaperRowSeparator()
            integrationRow(integration)
          }
        }
        promptSetupStatus
      }
    }

    private var paperConnectionProviders: some View {
      VStack(alignment: .leading, spacing: 0) {
        paperProviderRow("Cursor", client: .cursor) {
          Button("Open in Cursor") {
            manualSetupExpansion = false
            beginCursorSetup()
          }
          .disabled(isCursorSetupBlocked)
          .accessibilityIdentifier("settings-agents-open-cursor")
          .accessibilityHint("Requests Cursor’s install prompt. Cursor asks before installing; Fleck does not change existing access.")
        }
        .accessibilityElement(children: .contain)
        .settingsSearchAnchor(.agentsCursor, request: searchRequest)
        if cursorPresentationStatus != .idle || cursorSetupTask != nil {
          cursorSetupFeedback
            .padding(.leading, 16)
            .padding(.trailing, 16)
            .padding(.top, 12)
            .padding(.bottom, 14)
        }
        SettingsPaperRowSeparator()
        paperProviderRow("Visual Studio Code", client: .visualStudioCode) {
          Button("Open in VS Code") {
            manualSetupExpansion = false
            beginVisualStudioCodeSetup()
          }
          .disabled(isCursorSetupBlocked)
          .accessibilityIdentifier("settings-agents-open-vscode")
          .accessibilityHint("Opens VS Code to review the setup. This does not change note access.")
        }
        .accessibilityElement(children: .contain)
        .settingsSearchAnchor(.agentsVisualStudioCode, request: searchRequest)
        if visualStudioCodePresentationStatus != .idle || visualStudioCodeSetupTask != nil {
          visualStudioCodeSetupFeedback
            .padding(.leading, 16)
            .padding(.trailing, 16)
            .padding(.top, 12)
            .padding(.bottom, 14)
        }
        SettingsPaperRowSeparator()
        paperTerminalProvider(.claudeCode, title: "Claude Code")
        SettingsPaperRowSeparator()
        paperTerminalProvider(.codex, title: "Codex CLI")
      }
      .padding(.vertical, 1)
      .settingsPaperCard()
    }

    private var showsProfilesBeforeManualSetup: Bool {
      let profiles = activeProfiles
      guard !profiles.isEmpty else { return false }
      guard profiles.count == 1, let profile = profiles.first,
        appState.capabilityProfile(profile.id)?.grantRevision == 0
      else { return true }
      let pendingRequests = [appState.cursorInstallRequest, appState.visualStudioCodeInstallRequest]
      return !pendingRequests.compactMap { $0 }.contains {
        $0.isNewProfile && $0.awaitsContact(from: profile)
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
      let notice = CursorSetupNotice(attempt: cursorAttemptID, status: status)
      return VStack(alignment: .leading, spacing: darkSolid ? 8 : 6) {
        if darkSolid && status == .requestSent {
          Text("Open request sent")
            .font(SettingsPaperStyle.referenceFont(uiFont,
              size: SettingsPaperStyle.scaled(13, for: dynamicTypeSize), weight: .semibold))
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: SettingsPaperStyle.scaled(18, for: dynamicTypeSize), alignment: .leading)
            .accessibilityIdentifier("settings-agents-cursor-request-sent")
          Text("In Cursor, review the Fleck MCP server details before adding it.")
            .font(SettingsPaperStyle.referenceFont(uiFont, size: SettingsPaperStyle.scaled(12, for: dynamicTypeSize)))
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: SettingsPaperStyle.scaled(17, for: dynamicTypeSize), alignment: .leading)
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
          Text("Nothing opened? Use \(AgentIntegrationKind.genericCLI.settingsTitle) below or retry from the local profile.")
            .font(SettingsPaperStyle.referenceFont(uiFont, size: SettingsPaperStyle.scaled(12, for: dynamicTypeSize)))
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: SettingsPaperStyle.scaled(17, for: dynamicTypeSize), alignment: .leading)
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
        } else if let message = status.message, expiredCursorNotice != notice {
          Text(status == .manualFallback && appState.cursorApplicationUnavailable
            ? "Fleck couldn’t find Cursor on this Mac. Use \(AgentIntegrationKind.genericCLI.settingsTitle) or install Cursor and retry."
            : message)
            .font(.caption)
            .foregroundStyle(
              status.isError ? theme.color(.error) : Color.secondary
            )
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            .task(id: notice) {
              guard let delay = notice.expiryDelay else { return }
              do { try await Task.sleep(for: delay) } catch { return }
              guard !Task.isCancelled, cursorAttemptID == notice.attempt, cursorPresentationStatus == notice.status
              else { return }
              expiredCursorNotice = notice
            }
        }
        if darkSolid && (status == .manualFallback || status == .profileSelectionRequired)
        {
          paperSetupActionRow("Copy a local configuration without opening Cursor.") {
            AgentPaperManualSetupButton(isExpanded: showsCursorManualSetup, onActivate: toggleCursorManualSetup)
          }
          if showsCursorManualSetup { cursorManualSetup }
        }
        if cursorSetupTask != nil {
          Button("Cancel setup", role: .cancel) {
            cancelCursorSetup()
          }
          .controlSize(.small)
        }
      }
    }

    private func toggleCursorManualSetup() {
      withAnimation(AppMotion(reduceMotion: reduceMotion).surface) {
        showsCursorManualSetup.toggle()
      }
    }

    private var cursorManualSetup: some View {
      let profiles = activeProfiles.filter {
        $0.displayName == AgentInstallClient.cursor.rawValue && appState.capabilityProfile($0.id) != nil
      }
      let selectedProfile = profiles.first { $0.id == cursorManualProfileID }
        ?? (profiles.count == 1 ? profiles.first : nil)
      return VStack(alignment: .leading, spacing: 8) {
        if !appState.isAgentWorkspaceAvailable {
          paperText("The workspace is unavailable. Local setup can’t be prepared right now.", size: 12)
        } else if !appState.isAgentConnectorInstalled {
          paperSetupActionRow("Install the Agent Connector to get a runnable configuration.") {
            connectorButton.buttonStyle(AgentSettingsPaperButton())
          }
        } else if profiles.isEmpty {
          paperSetupActionRow("Create a local Cursor profile with no note access.") {
            Button("Add Cursor profile") {
              manualProfileTask = Task {
                defer { manualProfileTask = nil }
                if let profile = await appState.addAgentProfile(named: AgentInstallClient.cursor.rawValue),
                  !Task.isCancelled {
                  cursorManualProfileID = profile.id
                }
              }
            }
            .buttonStyle(AgentSettingsPaperButton())
            .disabled(isCursorSetupBlocked)
          }
        } else {
          if profiles.count > 1 {
            Picker("Cursor profile", selection: Binding<UUID?>(
              get: { selectedProfile?.id },
              set: { cursorManualProfileID = $0; failedCopy = nil }
            )) {
              Text("Choose a profile").tag(nil as UUID?)
              ForEach(profiles) { profile in
                Text("Cursor · \(profile.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(profile.id.uuidString.prefix(8))")
                  .tag(Optional(profile.id))
              }
            }
            .controlSize(.small)
          }
          if let selectedProfile,
            let configuration = appState.cursorManualConfiguration(profileID: selectedProfile.id)
          {
            cursorConfiguration(selectedProfile.id, value: configuration)
            paperText("This uses the profile’s existing note access. Opening or copying these instructions changes no grants.", size: 12)
          } else if selectedProfile != nil {
            paperText("The configuration is unavailable. Refresh the Agent Connector and check the selected local profile.", size: 12)
          } else {
            paperText("Choose an available Cursor profile to copy its configuration.", size: 12)
          }
        }
      }
      .foregroundStyle(SettingsPaperStyle.secondary(theme))
      .accessibilityElement(children: .contain)
      .accessibilityIdentifier("settings-agents-cursor-manual-instructions")
    }

    private func cursorConfiguration(_ profileID: UUID, value: String) -> some View {
      let action = AgentSetupCopy.cursorConfiguration(profileID)
      return VStack(alignment: .leading, spacing: 6) {
        paperSetupActionRow("In Cursor’s MCP settings, merge the Fleck entry under “mcpServers”. Keep existing entries.") {
          setupCopyButton(action, value: value, width: 132) {
            appState.cursorManualConfiguration(profileID: profileID)
          }
        }
        paperSetupCode(value)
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

    private func beginCursorSetup(
      profileID: UUID? = nil,
      expectedCapabilities: AgentProfileCapabilities? = nil
    ) {
      guard !isCursorSetupBlocked else { return }
      cursorAttemptID = UUID()
      if let profileID { cursorManualProfileID = profileID }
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
        if status == .requestSent {
          paperText("Open request sent", size: 13, weight: .semibold)
            .accessibilityIdentifier("settings-agents-vscode-request-sent")
          paperText("In VS Code, review the Fleck MCP server and its configuration destination before confirming.", size: 12)
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
            .lineSpacing(3)
            .frame(maxWidth: 500, alignment: .leading)
          paperText("Nothing opened? Retry from its local profile or use \(AgentIntegrationKind.genericCLI.settingsTitle) below.", size: 12)
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
        } else if let message = status.message(for: .visualStudioCode) {
          paperText(message, size: 12)
            .foregroundStyle(status.isError ? theme.color(.error) : SettingsPaperStyle.secondary(theme))
        }
        if status == .preparing, visualStudioCodeSetupTask != nil {
          Button("Cancel setup", role: .cancel) { visualStudioCodeSetupTask?.cancel() }
            .buttonStyle(AgentSettingsPaperButton())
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
          addButton(for: integration)
        }
      }
      .accessibilityElement(children: .contain)
      .settingsSearchAnchor(.agentIntegration(integration), request: searchRequest)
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
        guard !isCursorSetupBlocked else { return }
        if manual { manualSetupExpansion = true }
        promptStartedInManualSetup = manual
        promptCopyFeedback = nil
        copiedSetup[action] = nil
        failedCopy = nil
        promptSetupTask = Task {
          defer { promptSetupTask = nil }
          guard let prompt = await appState.prepareAgentConnectionPrompt(
            for: integration,
            profileID: profileID,
            expectedCapabilities: expectedCapabilities
          ), !Task.isCancelled else { return }
          if copyText(prompt) {
            showCopied(action)
            promptCopyFeedback = "Prompt copied. Paste it into your agent and approve its setup changes. New profiles have no note access; choose Edit Capabilities below to share notes."
          } else {
            promptCopyFeedback = "Could not copy the prompt. Try copying it again."
          }
        }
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

    private func addButton(for integration: AgentIntegrationKind, selectForSetup: Bool = false) -> some View {
      Button(integration.addButtonTitle) {
        guard !isCursorSetupBlocked else { return }
        if selectForSetup && integration == .genericCLI { manualSetupExpansion = true }
        manualProfileTask = Task {
          defer { manualProfileTask = nil }
          let profile = await appState.addAgentProfile(named: integration.displayName)
          if selectForSetup && !Task.isCancelled, let profile {
            selectSetupProfile(profile.id, for: integration)
          }
        }
      }
      .disabled(
        isCursorSetupBlocked || !AgentConnectorPresentation.canAddIntegration(
          workspaceAvailable: appState.isAgentWorkspaceAvailable,
          connectorInstalled: appState.isAgentConnectorInstalled
        )
      )
    }

    private var activeProfiles: [AgentIntegrationProfile] {
      AgentProfilesPresentation.active(appState.agentProfiles)
    }

    private var connectedProfiles: some View {
      VStack(alignment: .leading, spacing: darkSolid ? 9 : 8) {
        if darkSolid {
          if activeProfiles.isEmpty { paperGroupLabel("Connected profiles") }
        } else {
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
        if profiles.isEmpty && darkSolid {
          paperText("No integrations connected yet.", size: 12)
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 43, alignment: .leading)
            .settingsPaperCard()
        } else if profiles.isEmpty {
          Text("Choose an agent above to get started. The local connector is prepared automatically.")
            .font(.caption)
            .foregroundStyle(.secondary)
            .settingsPaperCard()
        } else {
          ForEach(profiles) { profile in
            if darkSolid {
              paperConnectedProfile(profile)
            } else {
              connectedProfile(profile).settingsPaperCard()
            }
          }
        }
      }
      .accessibilityElement(children: .contain)
      .settingsSearchAnchor(.agentsConnectedProfiles, request: searchRequest)
    }

    private func paperGroupLabel(_ title: String) -> some View {
      paperText(title, size: 12, weight: .semibold)
        .foregroundStyle(SettingsPaperStyle.section(theme))
        .frame(minHeight: 17, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
    }

    private func paperText(_ text: String, size: CGFloat, weight: Font.Weight = .regular) -> some View {
      Text(text)
        .font(uiFont.font(size: SettingsPaperStyle.scaled(size, for: dynamicTypeSize), weight: weight))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func paperRow<Accessory: View>(
      height: CGFloat,
      title: String,
      detail: String? = nil,
      @ViewBuilder accessory: () -> Accessory
    ) -> some View {
      let layout = dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        : AnyLayout(HStackLayout(spacing: 12))
      return layout {
        VStack(alignment: .leading, spacing: 2) {
          paperText(title, size: 13).foregroundStyle(SettingsPaperStyle.title(theme))
          if let detail {
            paperText(detail, size: 12).foregroundStyle(SettingsPaperStyle.secondary(theme))
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        accessory()
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 6)
      .frame(minHeight: height, alignment: .leading)
    }

    private func paperProviderRow<Accessory: View>(
      _ title: String,
      client: AgentInstallClient? = nil,
      @ViewBuilder accessory: () -> Accessory
    ) -> some View {
      let layout = dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        : AnyLayout(HStackLayout(spacing: 12))
      return layout {
        HStack(spacing: 12) {
          Group {
            if let client,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: client.bundleIdentifier)
            {
              Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable()
                .scaledToFit()
            } else {
              Color.clear
            }
          }
            .frame(width: 32, height: 32)
            .accessibilityHidden(true)
          paperText(title, size: 13)
            .foregroundStyle(SettingsPaperStyle.title(theme))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        accessory()
          .buttonStyle(AgentSettingsPaperButton(width: 132))
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
      .frame(minHeight: 55, alignment: .leading)
    }

    private func paperTerminalProvider(
      _ integration: AgentIntegrationKind,
      title: String
    ) -> some View {
      let isExpanded = expandedProvider == integration
      return VStack(alignment: .leading, spacing: 0) {
        paperProviderRow(title) {
          Button(isExpanded ? "Hide setup" : "Show setup") {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
              expandedProvider = isExpanded ? nil : integration
              if !isExpanded {
                manualSetupExpansion = false
              }
            }
          }
          .accessibilityLabel(isExpanded ? "Hide \(title) setup" : "Show \(title) setup")
          .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        }
        if isExpanded {
          paperTerminalSetup(for: integration)
            .padding(.leading, 16)
            .padding(.trailing, 16)
            .padding(.top, 10)
            .padding(.bottom, 14)
            .transition(.opacity)
        }
      }
      .accessibilityElement(children: .contain)
      .settingsSearchAnchor(.agentIntegration(integration), request: searchRequest)
    }

    private var eventSubscriptions: some View {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text("Event subscriptions")
            .font(.headline)
          Spacer()
          Button("Refresh Status") {
            Task { await appState.refreshAgentEventMonitoring() }
          }
          .controlSize(.small)
          .accessibilityLabel("Refresh event subscription status")
        }
        Text(AgentEventOwnerPresentation.renewalConsentDescription)
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        Text(AgentEventOwnerPresentation.receiptDescription)
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        if let error = appState.agentEventMonitoringError {
          Text(AgentEventOwnerPresentation.operationErrorDescription(error))
            .font(.caption)
            .foregroundStyle(.orange)
        }
        if appState.agentEventSubscriptions.isEmpty {
          Text(
            appState.agentEventMonitoringError == nil
              ? "No subscriptions are listed. Refresh status to check this Mac."
              : "No saved subscription details are available."
          )
          .font(.caption)
          .foregroundStyle(.secondary)
        } else {
          ForEach(appState.agentEventSubscriptions) { subscription in
            eventSubscriptionRow(subscription)
          }
        }
      }
    }

    private func eventSubscriptionRow(
      _ subscription: AgentEventOwnerSummary
    ) -> some View {
      let eventTitle = AgentEventOwnerPresentation.eventTitle(subscription.event)
      let statusTitle = AgentEventOwnerPresentation.statusTitle(for: subscription.state)
      let statusDetail = AgentEventOwnerPresentation.statusDetail(for: subscription.state)
      let profileName =
        appState.agentProfiles.first {
          $0.id == subscription.profileID
        }?.displayName ?? "Unavailable"
      let scopeSummary = AgentEventOwnerPresentation.scopeSummary(
        for: subscription.scope,
        in: appState.workspace
      )
      let callbackHost = AgentEventOwnerPresentation.callbackHost(from: subscription.callbackHost)
      let approvalTitle = AgentEventOwnerPresentation.approvalActionTitle(
        for: subscription.state,
        allowsAutomaticRenewal: subscription.allowsAutomaticRenewal
      )

      return VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .firstTextBaseline) {
          Text(eventTitle)
            .font(.callout.weight(.medium))
          Spacer()
          Text(statusTitle)
            .font(.caption.weight(.semibold))
            .accessibilityLabel("Subscription status: \(statusTitle)")
        }
        Text("Profile: \(profileName)")
          .font(.caption)
          .foregroundStyle(.secondary)
        Text("Scope: \(scopeSummary)")
          .font(.caption)
        Text("Callback host: \(callbackHost)")
          .font(.caption)
        Text(statusDetail)
          .font(.caption)
          .foregroundStyle(.secondary)
        if approvalTitle != nil {
          Toggle(
            "Allow automatic renewal",
            isOn: Binding(
              get: { ownerConsentSelection.allowsAutomaticRenewal(for: subscription) },
              set: { enabled in
                ownerConsentSelection.setAutomaticRenewal(enabled, for: subscription)
              }
            )
          )
          .accessibilityHint(AgentEventOwnerPresentation.renewalConsentDescription)
        }
        Text(
          subscription.allowsAutomaticRenewal
            ? "Automatic renewal approved for this same scope and host"
            : "Automatic renewal not approved"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        Text(
          "Expires \(subscription.expiresAt.formatted(date: .abbreviated, time: .shortened))"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        if let lastReceiptAt = subscription.lastReceiptAt {
          Text(
            "Last callback receipt: \(lastReceiptAt.formatted(date: .abbreviated, time: .shortened))"
          )
          .font(.caption)
          .foregroundStyle(.secondary)
        }
        HStack(spacing: 8) {
          if let title = approvalTitle {
            Button(title) {
              let options = ownerConsentSelection.consumeApprovalOptions(for: subscription)
              Task {
                await appState.setAgentEventMonitoring(
                  subscriptionID: subscription.id,
                  enabled: options.enabled,
                  allowsAutomaticRenewal: options.allowsAutomaticRenewal,
                  expectedConsentGenerationID: subscription.consentGenerationID
                )
              }
            }
            .disabled(!ownerConsentSelection.canApplyApproval(for: subscription))
            .accessibilityHint(AgentEventOwnerPresentation.renewalConsentDescription)
          }
          Button("Pause") {
            ownerConsentSelection.setAutomaticRenewal(false, for: subscription)
            Task {
              await appState.setAgentEventMonitoring(
                subscriptionID: subscription.id,
                enabled: false,
                allowsAutomaticRenewal: false
              )
            }
          }
          .disabled(!AgentEventOwnerPresentation.canPause(subscription.state))
          Button("Remove…", role: .destructive) {
            subscriptionPendingRemoval = subscription
          }
        }
        .controlSize(.small)
      }
      .padding(.vertical, 8)
    }

    private var globalPrivacyControls: some View {
      DisclosureGroup("Global privacy") {
        VStack(alignment: .leading, spacing: 8) {
          Text(AgentEventOwnerPresentation.globalPrivacyDescription)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
          DisclosureGroup("Private notes") {
            if appState.workspace.notes.isEmpty {
              Text("No notes")
                .font(.caption)
                .foregroundStyle(.secondary)
            } else {
              ForEach(appState.workspace.notes) { note in
                Toggle(
                  "Exclude \(note.displayTitle) from all agents",
                  isOn: privateNoteBinding(for: note.id)
                )
                .accessibilityHint("Overrides note grants for every agent profile")
              }
            }
          }
          DisclosureGroup("Private folders") {
            if appState.workspace.folders.isEmpty {
              Text("No folders")
                .font(.caption)
                .foregroundStyle(.secondary)
            } else {
              ForEach(appState.workspace.folders, id: \.id) { folder in
                Toggle(
                  "Exclude folder “\(folder.name)” from all agents",
                  isOn: privateFolderBinding(for: folder.id)
                )
                .accessibilityHint(
                  "Overrides folder grants for every agent profile and excludes notes in this folder"
                )
              }
            }
          }
        }
        .padding(.top, 4)
      }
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
          title: "Install the local connector",
          detail: "The connector stays on this Mac and opens no network listener."
        )
        setupStep(
          number: 2,
          title: "Add an integration",
          detail: "Choose one of the available integrations above."
        )
        setupStep(
          number: 3,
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

    private func paperConnectedProfile(_ profile: AgentIntegrationProfile) -> some View {
      let layout = dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        : AnyLayout(HStackLayout(spacing: 8))
      let lastSeen = profile.lastConnectedAt.map {
        "Last seen \($0.formatted(.relative(presentation: .named, unitsStyle: .wide)))"
      } ?? "Awaiting first contact"
      let capabilities = appState.capabilityProfile(profile.id)
      let showsProfileActions = expandedProfileIDs.contains(profile.id)
      return VStack(alignment: .leading, spacing: 0) {
        layout {
          paperText(AgentProfilesPresentation.title(profile), size: 13, weight: .semibold)
          Image(systemName: profile.lastConnectedAt == nil ? "minus" : "checkmark")
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
            .accessibilityHidden(true)
          paperText(lastSeen, size: 13, weight: .medium)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(lastConnection(profile))
          Button {
            withAnimation(AppMotion(reduceMotion: reduceMotion).surface) {
              if showsProfileActions {
                expandedProfileIDs.remove(profile.id)
              } else {
                expandedProfileIDs.insert(profile.id)
              }
            }
          } label: {
            HStack(spacing: 5) {
              paperText("Local profile", size: 12)
              Image(systemName: showsProfileActions ? "chevron.down" : "chevron.right")
                .font(.system(size: 8, weight: .medium))
            }
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
            .frame(minHeight: 28)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Profile setup and revocation for \(AgentProfilesPresentation.title(profile))")
          .accessibilityValue(showsProfileActions ? "Expanded" : "Collapsed")
          .help("Profile setup and revocation")
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 41, alignment: .leading)
        if let capabilities {
          SettingsPaperRowSeparator()
          let scope = paperProfileScope(capabilities, hasContact: profile.lastConnectedAt != nil)
          layout {
            VStack(alignment: .leading, spacing: 3) {
              HStack(spacing: 8) {
                paperText("Note access", size: 13, weight: .semibold)
                paperText(scope.title, size: 12)
                  .foregroundStyle(SettingsPaperStyle.section(theme))
                  .accessibilityIdentifier("settings-agents-note-scope")
              }
              paperText(scope.detail, size: 12)
                .foregroundStyle(SettingsPaperStyle.secondary(theme))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            editCapabilitiesButton(profile)
              .buttonStyle(AgentSettingsPaperButton(width: 132))
          }
          .padding(.horizontal, 16)
          .padding(.vertical, 8)
          .frame(minHeight: 58, alignment: .leading)
        }
        if showsProfileActions {
          SettingsPaperRowSeparator()
          VStack(alignment: .leading, spacing: 7) {
            if let capabilities {
              cursorProfileActions(profile, capabilities: capabilities)
              visualStudioCodeProfileActions(profile, capabilities: capabilities)
              if let integration = AgentIntegrationKind(rawValue: profile.displayName) {
                paperSetupActionRow("For guided setup, paste the prompt into your AI app’s chat.") {
                  connectionPromptButton(
                    for: integration, profileID: profile.id, expectedCapabilities: capabilities
                  )
                  .buttonStyle(AgentSettingsPaperButton(width: 132))
                }
              }
            }
            profileSnippet(profile)
          }
          .buttonStyle(AgentSettingsPaperButton())
          .padding(.horizontal, 16)
          .padding(.vertical, 10)
          if profile.displayName != AgentInstallClient.cursor.rawValue || capabilities == nil {
            SettingsPaperRowSeparator()
            revokeProfileButton(profile)
              .buttonStyle(AgentSettingsPaperButton())
              .frame(maxWidth: .infinity, alignment: .trailing)
              .padding(.horizontal, 16)
              .padding(.vertical, 10)
          }
        }
      }
      .foregroundStyle(SettingsPaperStyle.title(theme))
      .frame(maxWidth: .infinity, alignment: .leading)
      .settingsPaperCard()
    }

    private func paperProfileScope(
      _ capabilities: AgentProfileCapabilities,
      hasContact: Bool
    ) -> (title: String, detail: String) {
      guard appState.isAgentWorkspaceAvailable else {
        return ("Unavailable", "Note access can’t be verified while the workspace is unavailable.")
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
          return ("None", "Global privacy excludes the notes granted to this profile.")
        }
        if !authorization.readableNoteIDs.isEmpty {
          return ("None", "No note reading or writing tools are enabled for this profile.")
        }
        return ("None", hasContact
          ? "Connecting doesn’t grant access to any notes."
          : capabilities.grants.isEmpty
            ? "No notes have been granted to this profile."
            : "No current notes are in scope for this profile.")
      }
      let counts = [
        readOnly > 0 ? "\(readOnly) read only" : nil,
        writeOnly > 0 ? "\(writeOnly) write only" : nil,
        readWrite > 0 ? "\(readWrite) read & write" : nil,
      ].compactMap { $0 }.joined(separator: " · ")
      let title = readWrite > 0 || (readOnly > 0 && writeOnly > 0)
        ? "Read + write" : writeOnly > 0 ? "Write only" : "Read only"
      return ("\(title) · \(noteCount == 1 ? "1 note" : "\(noteCount) notes")", counts)
    }

    private func editCapabilitiesButton(_ profile: AgentIntegrationProfile) -> some View {
      Button("Edit Capabilities…") { profileForCapabilities = profile }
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

    private var isManualSetupExpanded: Bool {
      manualSetupExpansion ?? activeProfiles.isEmpty
    }

    private var showsPromptStatusInManualSetup: Bool {
      promptStartedInManualSetup && isManualSetupExpanded
    }

    private var paperManualSetup: some View {
      DisclosureGroup(AgentIntegrationKind.genericCLI.settingsTitle, isExpanded: Binding(
        get: { isManualSetupExpanded },
        set: { manualSetupExpansion = $0 }
      )) {
        let values = paperSetupValues(for: .genericCLI)
        VStack(alignment: .leading, spacing: 8) {
          Text("Connect another local AI app")
            .font(uiFont.font(size: SettingsPaperStyle.scaled(13, for: dynamicTypeSize), weight: .semibold))
            .tracking(uiFont.fontName == nil ? 0.9 : 0)
            .fixedSize(horizontal: false, vertical: true)
          paperText("In your AI app on this Mac, open its MCP settings and add a local (stdio) server.", size: 12)
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
          SettingsPaperSegmentPicker(
            title: "Setup format", selection: $setupFormat,
            options: [(.json, "JSON", 56), (.command, "Command & arguments", 158)]
          )
          .onChange(of: setupFormat) {
            failedCopy = nil
          }
          if setupFormat == .command {
            let commandAction: AgentSetupCopy = values == nil ? .exampleCommand : .command
            let argumentsAction: AgentSetupCopy = values == nil ? .exampleArguments : .arguments
            let command = "/path/to/fleck"
            let arguments = ["mcp", "--profile", "<profile-id>"].joined(separator: "\n")
            VStack(alignment: .leading, spacing: 8) {
              paperText(values == nil
                ? "Example only. Install the connector and choose a local profile to use these fields."
                : "Paste the executable into Command. Add each argument separately, in order.", size: 12)
                .foregroundStyle(SettingsPaperStyle.secondary(theme))
              paperSetupValueRow("Command", content: paperSetupCode(values?.command ?? command),
                copyValue: values?.command ?? command, action: commandAction) {
                let current = paperSetupValues(for: .genericCLI)?.command
                return values == nil && current == nil ? command : current
              }
              paperSetupValueRow("Arguments", content: paperSetupArguments(values?.arguments),
                copyValue: values?.arguments.joined(separator: "\n") ?? arguments, action: argumentsAction) {
                let current = paperSetupValues(for: .genericCLI)?.arguments.joined(separator: "\n")
                return values == nil && current == nil ? arguments : current
              }
              copyError(for: [commandAction, argumentsAction])
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .background(SettingsPaperStyle.chrome(theme), in: RoundedRectangle(cornerRadius: 6))
            .overlay {
              RoundedRectangle(cornerRadius: 6).strokeBorder(AgentSettingsPaper.codeEdge(theme))
            }
          } else {
            let action: AgentSetupCopy = values == nil ? .exampleConfiguration : .configuration
            let example = AgentPaperSetupValues.exampleConfiguration
            paperSetupActionRow(
              values == nil
                ? "Example JSON only. Configure a local profile before using it in another app."
                : "Paste into your AI app’s MCP JSON, or merge the Fleck entry without replacing other servers."
            ) {
              setupCopyButton(action, value: values?.configuration ?? example, width: 132) {
                let current = paperSetupValues(for: .genericCLI)?.configuration
                return values == nil && current == nil ? example : current
              }
            }
            paperSetupCode(values?.configuration ?? example)
            copyError(for: [action])
          }
          paperSetupActionRow("For guided setup, paste the prompt into your AI app’s chat.") {
            paperManualPromptButton
          }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .settingsPaperCard()
        paperSetupProfilePicker(for: .genericCLI)
          .accessibilityElement(children: .contain)
          .settingsSearchAnchor(.agentIntegration(.genericCLI), request: searchRequest)
          .padding(.horizontal, 16)
          .padding(.vertical, 6)
        integrationRow(.kimi)
        connectorStatus
        if showsPromptStatusInManualSetup { promptSetupStatus }
        if !showsProfilesBeforeManualSetup { connectedProfiles }
        agentManagementControls
      }
      .disclosureGroupStyle(AgentSettingsPaperDisclosure(minHeight: 36, contentSpacing: 11))
      .accessibilityElement(children: .contain)
      .settingsSearchAnchor(.agentsSetup, request: searchRequest)
    }

    private var paperManualPromptButton: some View {
      Group {
        if let profile = setupProfiles(for: .genericCLI).first(where: { $0.id == setupProfileIDs[.genericCLI] }),
          let capabilities = appState.capabilityProfile(profile.id)
        {
          connectionPromptButton(for: .genericCLI, profileID: profile.id, expectedCapabilities: capabilities,
            manual: true)
        } else {
          connectionPromptButton(for: .genericCLI, manual: true)
        }
      }
      .buttonStyle(AgentSettingsPaperButton(width: 132))
    }

    private func paperTerminalSetup(for integration: AgentIntegrationKind) -> some View {
      let values = paperSetupValues(for: integration)
      let command = values?.terminalCommand(for: integration)
      let action: AgentSetupCopy = command == nil ? .terminalExample(integration) : .terminal(integration)
      let isCodex = integration == .codex
      let example = integration == .codex
        ? "codex mcp add fleck-example -- /path/to/fleck mcp --profile PROFILE_ID"
        : "\(AgentClientSetup.claudeCodeCommandPrefix) fleck-example -- /path/to/fleck mcp --profile PROFILE_ID"
      return VStack(alignment: .leading, spacing: 8) {
        paperSetupActionRow(command == nil
          ? "Example only. Install the connector and choose a local profile for a runnable command."
          : isCodex
          ? "Paste and run the copied command in Terminal on this Mac."
          : "Run the command in Terminal from the intended project directory. It applies only to that project.") {
          setupCopyButton(action, value: command ?? example, width: 132) {
            let current = paperSetupValues(for: integration)?.terminalCommand(for: integration)
            return command == nil ? (current == nil ? example : nil) : current
          }
        }
        paperSetupCode(command ?? example)
        copyError(for: [action])
        if let values {
          paperText("In a new \(integration.displayName) session, use /mcp and look for \(values.serverName).", size: 12)
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
        }
        paperSetupProfilePicker(for: integration)
      }
    }

    private func paperSetupProfilePicker(for integration: AgentIntegrationKind) -> some View {
      let profiles = setupProfiles(for: integration)
      let selection = Binding<UUID?>(
        get: { profiles.first(where: { $0.id == setupProfileIDs[integration] })?.id },
        set: { selectSetupProfile($0, for: integration) }
      )
      let layout = dynamicTypeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        : AnyLayout(HStackLayout(spacing: 10))
      return VStack(alignment: .leading, spacing: 6) {
        layout {
          if !profiles.isEmpty {
            Picker("Local profile", selection: selection) {
              Text("Choose a profile").tag(nil as UUID?)
              ForEach(profiles) { profile in
                Text("\(AgentProfilesPresentation.title(profile)) · \(profile.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(profile.id.uuidString.prefix(8))")
                  .tag(Optional(profile.id))
              }
            }
            .controlSize(.small)
          }
          addButton(for: integration, selectForSetup: true)
            .buttonStyle(AgentSettingsPaperButton())
          if integration != .genericCLI {
            connectionPromptButton(for: integration)
              .buttonStyle(AgentSettingsPaperButton(width: 132))
          }
        }
        if !appState.isAgentWorkspaceAvailable {
          paperText("The workspace is unavailable. Local setup can’t be prepared right now.", size: 12)
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
        } else if !appState.isAgentConnectorInstalled {
          paperText("Install the Agent Connector below to copy a local configuration.", size: 12)
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
        } else if selection.wrappedValue == nil {
          paperText("Choose or add a local profile. New profiles start with no note access.", size: 12)
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
        } else {
          paperText("The configuration uses the selected profile’s existing access. Review it under Connected profiles.", size: 12)
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
        }
      }
    }

    private func setupProfiles(for integration: AgentIntegrationKind) -> [AgentIntegrationProfile] {
      AgentProfilesPresentation.active(appState.agentProfiles).filter {
        $0.displayName == integration.displayName && appState.capabilityProfile($0.id) != nil
      }
    }

    private func selectSetupProfile(_ id: UUID?, for integration: AgentIntegrationKind) {
      setupProfileIDs[integration] = id
      copiedSetup[.terminal(integration)] = nil
      if integration == .genericCLI {
        copiedSetup[.command] = nil
        copiedSetup[.arguments] = nil
        copiedSetup[.configuration] = nil
      }
      failedCopy = nil
    }

    private func paperSetupValues(for integration: AgentIntegrationKind) -> AgentPaperSetupValues? {
      guard
        appState.isAgentConnectorInstalled, appState.isAgentWorkspaceAvailable,
        let id = setupProfileIDs[integration],
        setupProfiles(for: integration).contains(where: { $0.id == id }),
        let helper = try? AgentBridgeInstaller.live().installedHelperURL
      else { return nil }
      return AgentPaperSetupValues(setup: AgentClientSetup(installedHelperURL: helper, profileID: id))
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

    private func privateNoteBinding(for noteID: UUID) -> Binding<Bool> {
      Binding(
        get: { appState.agentPrivateNoteIDs.contains(noteID) },
        set: { isPrivate in
          Task { await appState.setAgentNotePrivate(noteID: noteID, isPrivate: isPrivate) }
        }
      )
    }

    private func privateFolderBinding(for folderID: UUID) -> Binding<Bool> {
      Binding(
        get: { appState.agentPrivateFolderIDs.contains(folderID) },
        set: { isPrivate in
          Task { await appState.setAgentFolderPrivate(folderID: folderID, isPrivate: isPrivate) }
        }
      )
    }
  }
#endif
