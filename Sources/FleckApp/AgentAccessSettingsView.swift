#if os(macOS)
  import FleckCore
  import Foundation
  import SwiftUI

  struct AgentAccessSettingsView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var subscriptionPendingRemoval: AgentEventOwnerSummary?
    @State private var ownerConsentSelection = AgentEventOwnerConsentSelection()

    var body: some View {
      VStack(alignment: .leading, spacing: 16) {
        Text("Agent privacy")
          .font(.title2.weight(.semibold))
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 16) {
            globalPrivacyControls
            Divider()
            eventSubscriptions
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        HStack {
          Spacer()
          Button("Done") { dismiss() }
            .keyboardShortcut(.defaultAction)
        }
      }
      .padding(20)
      .frame(minWidth: 480, idealWidth: 540, minHeight: 420, idealHeight: 540)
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

    private var globalPrivacyControls: some View {
      VStack(alignment: .leading, spacing: 8) {
        Text("Global privacy")
          .font(.headline)
        Text(AgentEventOwnerPresentation.globalPrivacyDescription)
          .font(.caption)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
        Text("Private notes")
          .font(.subheadline.weight(.semibold))
        if appState.workspace.notes.isEmpty {
          Text("No notes").font(.caption).foregroundStyle(.secondary)
        } else {
          ForEach(appState.workspace.notes) { note in
            Toggle("Exclude \(note.displayTitle) from all agents", isOn: privateNoteBinding(for: note.id))
              .accessibilityHint("Overrides note grants for every agent profile")
              .accessibilityIdentifier("settings-agent-exclude-note-\(note.id.uuidString)")
          }
        }
        Text("Private folders")
          .font(.subheadline.weight(.semibold))
        if appState.workspace.folders.isEmpty {
          Text("No folders").font(.caption).foregroundStyle(.secondary)
        } else {
          ForEach(appState.workspace.folders, id: \.id) { folder in
            Toggle("Exclude folder “\(folder.name)” from all agents", isOn: privateFolderBinding(for: folder.id))
              .accessibilityHint("Overrides folder grants for every agent profile and excludes notes in this folder")
          }
        }
      }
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
          .accessibilityIdentifier("settings-agent-refresh-subscriptions")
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
