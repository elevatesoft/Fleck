#if os(macOS)
  import AppKit
  import FleckCore
  import Foundation
  import SwiftUI

  struct AgentPrivacyPresentation: ViewModifier {
    @Binding var isPresented: Bool

    func body(content: Content) -> some View {
      content
        .accessibilityHidden(isPresented)
        .sheet(isPresented: $isPresented) {
          AgentAccessSettingsView()
        }
    }
  }

  struct AgentAccessSettingsView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var subscriptionPendingRemoval: AgentEventOwnerSummary?
    @State private var ownerConsentSelection = AgentEventOwnerConsentSelection()
    @State private var noteFilter = ""
    @State private var lastCheckedAt: Date?

    var body: some View {
      VStack(spacing: 0) {
        header
        ScrollView {
          privacyRows
        }
      }
      .frame(width: 560)
      .frame(minHeight: 430, idealHeight: 760, maxHeight: 780)
      .background(SettingsPaperStyle.chrome(theme))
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

    private var header: some View {
      HStack(alignment: .top, spacing: 16) {
        VStack(alignment: .leading, spacing: 4) {
          privacyText(
            "Agent privacy", size: 18, weight: .semibold,
            color: SettingsPaperStyle.title(theme)
          )
          .accessibilityAddTraits(.isHeader)
          privacyText(
            "Private notes and folders are hidden from every connected agent, "
              + "even ones you granted access to.",
            size: 12,
            color: SettingsPaperStyle.secondary(theme)
          )
          .frame(maxWidth: 400, alignment: .leading)
        }
        Spacer(minLength: 0)
        Button("Done") { dismiss() }
          .buttonStyle(AgentPrivacyPaperButton(primary: true, height: 26, width: 58))
          .keyboardShortcut(.defaultAction)
      }
      .padding(.horizontal, 20)
      .padding(.top, 20)
      .padding(.bottom, 16)
      .background(SettingsPaperStyle.group(theme))
      .overlay(alignment: .bottom) { privacySeam }
    }

    private var privacyRows: some View {
      LazyVStack(alignment: .leading, spacing: 0) {
        let query = noteFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstNoteID = appState.workspace.notes.first { noteMatchesFilter($0, query: query) }?.id
        let lastNoteID = appState.workspace.notes.last { noteMatchesFilter($0, query: query) }?.id
        let folderNames = Dictionary(uniqueKeysWithValues: appState.workspace.folders.map { ($0.id, $0.name) })
        let folderCounts = appState.workspace.notes.reduce(into: [UUID: Int]()) { counts, note in
          if let folderID = note.folderID { counts[folderID, default: 0] += 1 }
        }
        privacySection {
          privacySectionHeader("Private notes") {
            privacyText(hiddenNotesSummary, size: 11, color: AgentPrivacyPaper.meta(theme))
          }
          noteFilterField
        }
        .padding(.bottom, 8)
        if let firstNoteID, let lastNoteID {
          ForEach(appState.workspace.notes) { note in
            if noteMatchesFilter(note, query: query) {
              let isInherited = isHiddenByFolder(note)
              privacyRow(
                icon: "doc.text",
                title: note.displayTitle,
                detail: noteDetail(for: note, folders: folderNames),
                showsSeparator: false
              ) {
                Toggle("Exclude \(note.displayTitle) from all agents", isOn: privateNoteBinding(for: note.id))
                  .labelsHidden()
                  .toggleStyle(.switch)
                  .controlSize(.small)
                  .tint(SettingsPaperStyle.switchTint(theme))
                  .disabled(isInherited)
                  .opacity(isInherited ? 0.6 : 1)
                  .accessibilityHint("Overrides note grants for every agent profile")
                  .accessibilityIdentifier("settings-agent-exclude-note-\(note.id.uuidString)")
              }
              .modifier(AgentPrivacyNoteCardRow(
                isFirst: note.id == firstNoteID, isLast: note.id == lastNoteID
              ))
            }
          }
        } else {
          privacyCard {
            privacyMessageRow(appState.workspace.notes.isEmpty ? "No notes" : "No notes match")
          }
        }
        privacySection {
          privacySectionHeader("Private folders") {
            privacyText("Hides every note inside", size: 11, color: AgentPrivacyPaper.meta(theme))
          }
          privacyCard {
            if appState.workspace.folders.isEmpty {
              privacyMessageRow("No folders")
            } else {
              ForEach(appState.workspace.folders, id: \.id) { folder in
                privacyRow(
                  icon: "folder",
                  title: folder.name,
                  detail: folderNoteCount(folderCounts[folder.id, default: 0])
                ) {
                  Toggle("Exclude folder “\(folder.name)” from all agents", isOn: privateFolderBinding(for: folder.id))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .tint(SettingsPaperStyle.switchTint(theme))
                    .accessibilityHint("Overrides folder grants for every agent profile and excludes notes in this folder")
                    .accessibilityIdentifier("settings-agent-exclude-folder-\(folder.id.uuidString)")
                }
              }
            }
          }
        }

        .padding(.top, 18)
        privacySection {
          Divider()
            .overlay(SettingsPaperStyle.seam(theme))
            .accessibilityHidden(true)
          privacySectionHeader("Event subscriptions") {
            if showsHeaderRefresh {
              refreshStatusControl
            }
          }
          privacyText(
            AgentEventOwnerPresentation.renewalConsentDescription,
            size: 11,
            color: AgentPrivacyPaper.meta(theme)
          )
          privacyText(
            AgentEventOwnerPresentation.receiptDescription,
            size: 11,
            color: AgentPrivacyPaper.meta(theme)
          )
          if let error = appState.agentEventMonitoringError {
            privacyText(
              AgentEventOwnerPresentation.operationErrorDescription(error),
              size: 11,
              color: AgentPrivacyPaper.destructive(theme)
            )
          }
          if appState.agentEventSubscriptions.isEmpty {
            if appState.agentEventMonitoringError == nil {
              SettingsInlineEmptyState(
                symbol: "bell",
                title: "No subscriptions on this Mac",
                detail: "Agents can ask to be told when notes change. Requests show up here.",
                actionTitle: "Refresh",
                actionID: "settings-agent-refresh-subscriptions",
                action: {
                  Task { await appState.refreshAgentEventMonitoring() }
                }
              )
            } else {
              privacyCard {
                privacyMessageRow("No saved subscription details are available.")
              }
            }
          } else {
            privacyCard {
              ForEach(appState.agentEventSubscriptions) { subscription in
                eventSubscriptionRow(subscription)
              }
            }
          }
        }
        .padding(.top, 18)
      }
      .padding(.horizontal, 20)
      .padding(.top, 18)
      .padding(.bottom, 20)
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

      return VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .top, spacing: 8) {
          VStack(alignment: .leading, spacing: 2) {
            privacyText(eventTitle, size: 13, color: AgentPrivacyPaper.ink(theme))
            privacyText(
              "\(profileName) · \(scopeSummary) · \(callbackHost)",
              size: 11,
              color: AgentPrivacyPaper.meta(theme)
            )
            .accessibilityLabel(
              "Profile: \(profileName), scope: \(scopeSummary), callback host: \(callbackHost)"
            )
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          privacyText(
            statusTitle, size: 11, weight: .semibold,
            color: AgentPrivacyPaper.label(theme)
          )
          .fixedSize()
          .accessibilityLabel("Subscription status: \(statusTitle)")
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
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(SettingsPaperStyle.switchTint(theme))
            .accessibilityHint(AgentEventOwnerPresentation.renewalConsentDescription)
          }
        }
        privacyText(statusDetail, size: 11, color: AgentPrivacyPaper.meta(theme))
        HStack(alignment: .center, spacing: 8) {
          VStack(alignment: .leading, spacing: 2) {
            privacyText(
              expirySummary(for: subscription), size: 11,
              color: AgentPrivacyPaper.meta(theme)
            )
            if let lastReceiptAt = subscription.lastReceiptAt {
              privacyText(
                "Last callback receipt: "
                  + lastReceiptAt.formatted(date: .abbreviated, time: .shortened),
                size: 11,
                color: AgentPrivacyPaper.meta(theme)
              )
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
          HStack(spacing: 6) {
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
              .buttonStyle(AgentPrivacyPaperButton(primary: true))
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
            .buttonStyle(AgentPrivacyPaperButton())
            .disabled(!AgentEventOwnerPresentation.canPause(subscription.state))
            Button("Remove…", role: .destructive) {
              subscriptionPendingRemoval = subscription
            }
            .buttonStyle(AgentPrivacyPaperButton(destructive: true))
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 14)
      .padding(.vertical, 12)
      .overlay(alignment: .bottom) { privacySeam }
    }

    private var showsHeaderRefresh: Bool {
      !appState.agentEventSubscriptions.isEmpty || appState.agentEventMonitoringError != nil
    }

    private var refreshStatusControl: some View {
      Button {
        Task {
          await appState.refreshAgentEventMonitoring()
          if appState.agentEventMonitoringError == nil {
            lastCheckedAt = Date()
          }
        }
      } label: {
        HStack(spacing: 5) {
          Image(systemName: "arrow.clockwise")
            .font(.system(size: 10, weight: .medium))
          privacyText(
            lastCheckedAt.map(checkedText) ?? "Refresh",
            size: 11,
            color: AgentPrivacyPaper.meta(theme)
          )
        }
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Refresh event subscription status")
      .accessibilityIdentifier("settings-agent-refresh-subscriptions")
    }

    private func checkedText(_ date: Date) -> String {
      let elapsed = max(0, Date().timeIntervalSince(date))
      if elapsed < 60 {
        return "Checked just now"
      }
      let minutes = Int(elapsed / 60)
      if minutes < 60 {
        return "Checked \(minutes) min ago"
      }
      return "Checked \(date.formatted(date: .omitted, time: .shortened))"
    }

    private func expirySummary(for subscription: AgentEventOwnerSummary) -> String {
      let expires = "Expires \(subscription.expiresAt.formatted(date: .abbreviated, time: .shortened))"
      return subscription.allowsAutomaticRenewal
        ? "\(expires) · renews automatically"
        : "\(expires) · renewal not approved"
    }

    private var hiddenNotesSummary: String {
      let hidden = appState.workspace.notes.reduce(into: 0) { total, note in
        if appState.agentPrivateNoteIDs.contains(note.id) || isHiddenByFolder(note) {
          total += 1
        }
      }
      return "\(hidden) of \(appState.workspace.notes.count) hidden"
    }

    private func noteMatchesFilter(_ note: Note, query: String) -> Bool {
      guard !query.isEmpty else { return true }
      return note.displayTitle.localizedCaseInsensitiveContains(query)
    }

    private func noteDetail(for note: Note, folders: [UUID: String]) -> String {
      guard let folderID = note.folderID, let folder = folders[folderID] else { return "No folder" }
      return isHiddenByFolder(note) ? "\(folder) · hidden by folder" : folder
    }

    private func folderNoteCount(_ count: Int) -> String {
      return count == 1 ? "1 note" : "\(count) notes"
    }

    private func isHiddenByFolder(_ note: Note) -> Bool {
      guard let folderID = note.folderID else { return false }
      return appState.agentPrivateFolderIDs.contains(folderID)
    }

    private func isHiddenByFolder(noteID: UUID) -> Bool {
      guard let note = appState.workspace.notes.first(where: { $0.id == noteID }) else {
        return false
      }
      return isHiddenByFolder(note)
    }

    private func privateNoteBinding(for noteID: UUID) -> Binding<Bool> {
      Binding(
        get: {
          appState.agentPrivateNoteIDs.contains(noteID) || isHiddenByFolder(noteID: noteID)
        },
        set: { isPrivate in
          guard !isHiddenByFolder(noteID: noteID) else { return }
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

    private var noteFilterField: some View {
      let shape = RoundedRectangle(cornerRadius: 7)
      return HStack(spacing: 8) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 11, weight: .medium))
          .foregroundStyle(AgentPrivacyPaper.glyph(theme))
        TextField("Filter notes", text: $noteFilter)
          .textFieldStyle(.plain)
          .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize)))
          .foregroundStyle(AgentPrivacyPaper.ink(theme))
          .accessibilityLabel("Filter notes")
          .accessibilityIdentifier("settings-agent-filter-notes")
      }
      .padding(.horizontal, 10)
      .frame(minHeight: SettingsPaperStyle.scaled(28, for: typeSize))
      .background(AgentPrivacyPaper.field(theme), in: shape)
      .overlay {
        shape.strokeBorder(SettingsPaperStyle.groupEdge(theme), lineWidth: 1)
          .allowsHitTesting(false)
      }
    }

    private func privacySection<Content: View>(
      @ViewBuilder content: () -> Content
    ) -> some View {
      VStack(alignment: .leading, spacing: 8) {
        content()
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func privacySectionHeader<Trailing: View>(
      _ title: String,
      @ViewBuilder trailing: () -> Trailing
    ) -> some View {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        privacyText(title, size: 12, weight: .semibold, color: SettingsPaperStyle.secondary(theme))
          .accessibilityAddTraits(.isHeader)
        Spacer(minLength: 8)
        trailing()
      }
      .padding(.horizontal, 2)
    }

    private func privacyCard<Content: View>(
      @ViewBuilder content: () -> Content
    ) -> some View {
      let shape = RoundedRectangle(cornerRadius: 9)
      return LazyVStack(alignment: .leading, spacing: 0, content: content)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsPaperStyle.group(theme), in: shape)
        .clipShape(shape)
        .overlay {
          shape.strokeBorder(SettingsPaperStyle.seam(theme), lineWidth: 1)
            .allowsHitTesting(false)
        }
    }

    private func privacyRow<Control: View>(
      icon: String,
      title: String,
      detail: String,
      showsSeparator: Bool = true,
      @ViewBuilder control: () -> Control
    ) -> some View {
      let label = HStack(spacing: 11) {
        Image(systemName: icon)
          .font(.system(size: 13))
          .foregroundStyle(AgentPrivacyPaper.glyph(theme))
          .frame(width: 15)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 1) {
          Text(title)
            .font(uiFont.font(size: SettingsPaperStyle.scaled(13, for: typeSize)))
            .foregroundStyle(AgentPrivacyPaper.ink(theme))
          Text(detail)
            .font(uiFont.font(size: SettingsPaperStyle.scaled(11, for: typeSize)))
            .foregroundStyle(AgentPrivacyPaper.meta(theme))
        }
        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
      }
      .accessibilityElement(children: .combine)
      return Group {
        if typeSize.isAccessibilitySize {
          VStack(alignment: .leading, spacing: 6) {
            label
            control()
          }
          .padding(.vertical, 6)
        } else {
          label
            .padding(.trailing, 55)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .trailing) { control() }
        }
      }
      .frame(
        maxWidth: .infinity,
        minHeight: SettingsPaperStyle.scaled(46, for: typeSize),
        alignment: .leading
      )
      .padding(.horizontal, 14)
      .overlay(alignment: .bottom) {
        if showsSeparator { privacySeam }
      }
    }

    private func privacyMessageRow(_ text: String) -> some View {
      privacyText(text, size: 12, color: AgentPrivacyPaper.meta(theme))
        .frame(
          maxWidth: .infinity,
          minHeight: SettingsPaperStyle.scaled(46, for: typeSize),
          alignment: .leading
        )
        .padding(.horizontal, 14)
    }

    private func privacyText(
      _ text: String,
      size: CGFloat,
      weight: Font.Weight = .regular,
      color: Color
    ) -> some View {
      Text(text)
        .font(uiFont.font(size: SettingsPaperStyle.scaled(size, for: typeSize), weight: weight))
        .foregroundStyle(color)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var privacySeam: some View {
      Rectangle()
        .fill(SettingsPaperStyle.seam(theme))
        .frame(height: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }

  private struct AgentPrivacyNoteCardRow: ViewModifier {
    @Environment(\.fleckThemeSnapshot) private var theme
    let isFirst: Bool
    let isLast: Bool

    func body(content: Content) -> some View {
      let top: CGFloat = isFirst ? 9 : 0
      let bottom: CGFloat = isLast ? 9 : 0
      let shape = UnevenRoundedRectangle(
        topLeadingRadius: top, bottomLeadingRadius: bottom,
        bottomTrailingRadius: bottom, topTrailingRadius: top
      )
      let seam = SettingsPaperStyle.seam(theme)
      return content
        .background(SettingsPaperStyle.group(theme), in: shape)
        .overlay {
          shape.strokeBorder(seam, lineWidth: 1)
            .padding(.top, isFirst ? 0 : -1)
            .padding(.bottom, isLast ? 0 : -1)
            .clipped()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .overlay(alignment: .bottom) {
          if !isLast {
            Rectangle()
              .fill(seam)
              .frame(height: 1)
              .allowsHitTesting(false)
              .accessibilityHidden(true)
          }
        }
    }
  }

  private enum AgentPrivacyPaper {
    static func ink(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(
        Color(nsColor: NSColor(hex: "#DCDCD8")!), fallback: .textPrimary, theme: theme)
    }
    static func meta(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(
        Color(nsColor: NSColor(hex: "#9A9A95")!), fallback: .caption, theme: theme)
    }
    static func label(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(
        Color(nsColor: NSColor(hex: "#B8B8B3")!), fallback: .textSecondary, theme: theme)
    }
    static func glyph(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(
        Color(nsColor: NSColor(hex: "#9C9C98")!), fallback: .caption, theme: theme)
    }
    static func field(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(
        Color(nsColor: NSColor(hex: "#303030")!), fallback: .raised, theme: theme)
    }
    static func primaryFill(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(
        Color(nsColor: NSColor(hex: "#E8E8E4")!), fallback: .accent, theme: theme)
    }
    static func primaryInk(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(
        Color(nsColor: NSColor(hex: "#1C1C1C")!), fallback: .accentText, theme: theme)
    }
    static func destructive(_ theme: FleckThemeSnapshot) -> Color {
      SettingsPaperStyle.color(
        Color(nsColor: NSColor(hex: "#E3958B")!), fallback: .error, theme: theme)
    }
  }

  private struct AgentPrivacyPaperButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var isHovered = false

    var primary = false
    var destructive = false
    var height: CGFloat = 24
    var width: CGFloat = 0

    func makeBody(configuration: Configuration) -> some View {
      let shape = RoundedRectangle(cornerRadius: 6)
      let fill = primary
        ? AgentPrivacyPaper.primaryFill(theme)
        : AgentPrivacyPaper.field(theme)
      let ink = primary
        ? AgentPrivacyPaper.primaryInk(theme)
        : destructive ? AgentPrivacyPaper.destructive(theme) : AgentPrivacyPaper.ink(theme)
      let edge = primary
        ? AgentPrivacyPaper.primaryFill(theme)
        : SettingsPaperStyle.groupEdge(theme)
      configuration.label
        .font(uiFont.font(size: SettingsPaperStyle.scaled(12, for: typeSize), weight: .medium))
        .foregroundStyle(ink)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 10)
        .frame(minWidth: typeSize.isAccessibilitySize ? 0 : width, minHeight: height)
        .background(fill.opacity(configuration.isPressed ? 0.82 : 1), in: shape)
        .overlay {
          shape.strokeBorder(edge, lineWidth: 1)
            .allowsHitTesting(false)
        }
        .overlay {
          shape
            .fill(Color.primary.opacity(isHovered && !configuration.isPressed ? 0.05 : 0))
            .allowsHitTesting(false)
        }
        .contentShape(shape)
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { isHovered = $0 }
    }
  }
#endif
