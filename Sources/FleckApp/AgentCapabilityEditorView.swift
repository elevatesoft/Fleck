#if os(macOS)
  import SwiftUI
  import FleckCore

  enum AgentNoteAccessLevel: String, CaseIterable, Equatable, Sendable {
    case off
    case read
    case write

    var title: String {
      switch self {
      case .off: "Off"
      case .read: "Read"
      case .write: "Read & Write"
      }
    }

    var authority: AgentAuthority? {
      switch self {
      case .off: nil
      case .read: .read
      case .write: .write
      }
    }
  }

  enum AgentFolderAccessLevel: String, CaseIterable, Equatable, Sendable {
    case off
    case currentNotes
    case includingFutureNotes

    var title: String {
      switch self {
      case .off: "Off"
      case .currentNotes: "Current notes only"
      case .includingFutureNotes: "Including future notes"
      }
    }
  }

  enum AgentNoteAccessRowState: Equatable, Sendable {
    case editable
    case inheritedFolder
    case unavailable
  }

  struct AgentNoteAccessContext: Equatable, Sendable {
    let noteID: UUID
    let noteExists: Bool
    let noteFolderID: UUID?
    let folderExists: Bool
  }

  enum AgentCapabilityPresentation {
    static let noToolsOrNotesGranted = "No tools or notes granted"
    static let futureFolderConfirmationMessage =
      "This profile will automatically gain access to notes moved into this folder."
    static let unassignedLegacySharesLabel = "Unassigned legacy shares"
    static let conflictMessage =
      "This capability profile changed. Reload it before saving."

    struct ProfileSummary: Equatable, Sendable {
      let summary: String
      let scopeSummary: String
      let toolsSummary: String
      let accessibilityLabel: String
      let futureFolderSummaries: [String]
    }

    static func requiresBroadGrantConfirmation(
      scope: AgentGrantScope
    ) -> Bool {
      if case .folderIncludingFutureNotes = scope { return true }
      return false
    }

    static func isShared(
      noteID: UUID,
      activeProfiles: [AgentProfileCapabilities],
      workspace: Workspace
    ) -> Bool {
      activeProfiles.contains { profile in
        AgentCapabilityPolicy.authorizationSnapshot(
          for: profile,
          workspace: workspace
        ).readableNoteIDs.contains(noteID)
      }
    }

    static func profileSummary(
      for profile: AgentProfileCapabilities,
      isActive: Bool,
      workspace: Workspace,
      unassignedLegacyNoteIDs: Set<UUID> = []
    ) -> ProfileSummary {
      guard isActive else { return emptySummary }
      let snapshot = AgentCapabilityPolicy.authorizationSnapshot(
        for: profile,
        workspace: workspace
      )
      let hasReadScope = !snapshot.readableNoteIDs.isEmpty
      let hasWriteScope = !snapshot.writableNoteIDs.isEmpty
      let scopeSummary: String
      if hasWriteScope {
        scopeSummary = "Read + Write"
      } else if hasReadScope {
        scopeSummary = "Read"
      } else {
        scopeSummary = noToolsOrNotesGranted
      }
      let toolsSummary: String
      if snapshot.availableCapabilities.isEmpty {
        toolsSummary = "No tools"
      } else if snapshot.availableCapabilities.count == 1 {
        toolsSummary = "1 tool"
      } else {
        toolsSummary = "\(snapshot.availableCapabilities.count) tools"
      }
      let futureFolderSummaries = profile.grants.compactMap { grant -> String? in
        guard
          case let .folderIncludingFutureNotes(folderID) = grant.scope,
          grant.authority.allows(.read),
          let folder = workspace.folders.first(where: { $0.id == folderID })
        else { return nil }
        return futureFolderSummary(folderName: folder.name)
      }
      .sorted()
      let summary = !hasReadScope && snapshot.availableCapabilities.isEmpty
        ? noToolsOrNotesGranted
        : scopeSummary
      let unassignedSuffix = unassignedLegacyNoteIDs.isEmpty
        ? ""
        : ". \(unassignedLegacySharesLabel)"
      return ProfileSummary(
        summary: summary,
        scopeSummary: scopeSummary,
        toolsSummary: toolsSummary,
        accessibilityLabel: "Agent capabilities: \(summary)\(unassignedSuffix)",
        futureFolderSummaries: futureFolderSummaries
      )
    }

    static func futureFolderSummary(folderName: String) -> String {
      "Includes future notes in “\(folderName)”"
    }

    static func noteAccessContext(
      for noteID: UUID,
      in workspace: Workspace
    ) -> AgentNoteAccessContext {
      guard let note = workspace.notes.first(where: { $0.id == noteID }) else {
        return AgentNoteAccessContext(
          noteID: noteID,
          noteExists: false,
          noteFolderID: nil,
          folderExists: false
        )
      }
      let folderExists = note.folderID.map { folderID in
        workspace.folders.contains(where: { $0.id == folderID })
      } ?? false
      return AgentNoteAccessContext(
        noteID: noteID,
        noteExists: true,
        noteFolderID: note.folderID,
        folderExists: folderExists
      )
    }

    static func noteAccessContextIsUnchanged(
      noteID: UUID,
      captured: AgentNoteAccessContext,
      workspace: Workspace
    ) -> Bool {
      captured == noteAccessContext(for: noteID, in: workspace)
    }

    static func noteAccess(
      for noteID: UUID,
      profile: AgentProfileCapabilities,
      workspace: Workspace
    ) -> AgentNoteAccessLevel {
      let snapshot = AgentCapabilityPolicy.authorizationSnapshot(
        for: profile,
        workspace: workspace
      )
      if snapshot.writableNoteIDs.contains(noteID) { return .write }
      if snapshot.readableNoteIDs.contains(noteID) { return .read }
      return .off
    }

    static func explicitNoteAccess(
      for noteID: UUID,
      profile: AgentProfileCapabilities
    ) -> AgentNoteAccessLevel {
      let directGrants = profile.grants.filter { grant in
        if case let .note(grantedNoteID) = grant.scope {
          return grantedNoteID == noteID
        }
        return false
      }
      if directGrants.contains(where: { $0.authority.allows(.write) }) {
        return .write
      }
      if directGrants.contains(where: { $0.authority.allows(.read) }) {
        return .read
      }
      return .off
    }

    static func materializeCurrentFolderNotes(
      folderID: UUID,
      workspace: Workspace,
      directAccess: [UUID: AgentNoteAccessLevel],
      materializedAccess: [UUID: AgentNoteAccessLevel]
    ) -> (
      directAccess: [UUID: AgentNoteAccessLevel],
      materializedAccess: [UUID: AgentNoteAccessLevel]
    ) {
      var updatedDirectAccess = directAccess
      var updatedMaterializedAccess = materializedAccess
      for note in workspace.notes where note.folderID == folderID {
        guard updatedDirectAccess[note.id] != .write else { continue }
        if updatedMaterializedAccess[note.id] == nil {
          updatedMaterializedAccess[note.id] = updatedDirectAccess[note.id] ?? .off
        }
        updatedDirectAccess[note.id] = .write
      }
      return (updatedDirectAccess, updatedMaterializedAccess)
    }

    static func restoreMaterializedCurrentFolderNotes(
      folderID: UUID,
      workspace: Workspace,
      directAccess: [UUID: AgentNoteAccessLevel],
      materializedAccess: [UUID: AgentNoteAccessLevel]
    ) -> (
      directAccess: [UUID: AgentNoteAccessLevel],
      materializedAccess: [UUID: AgentNoteAccessLevel]
    ) {
      var updatedDirectAccess = directAccess
      var updatedMaterializedAccess = materializedAccess
      for note in workspace.notes where note.folderID == folderID {
        guard let previousLevel = updatedMaterializedAccess.removeValue(forKey: note.id)
        else { continue }
        if previousLevel == .off {
          updatedDirectAccess.removeValue(forKey: note.id)
        } else {
          updatedDirectAccess[note.id] = previousLevel
        }
      }
      return (updatedDirectAccess, updatedMaterializedAccess)
    }

    static func rebaseMaterializedAccess(
      assignedNoteIDs: Set<UUID>,
      materializedAccess: [UUID: AgentNoteAccessLevel]
    ) -> [UUID: AgentNoteAccessLevel] {
      var rebasedAccess = materializedAccess
      for noteID in assignedNoteIDs {
        rebasedAccess.removeValue(forKey: noteID)
      }
      return rebasedAccess
    }

    static func capabilityReplacement(
      baseline: AgentProfileCapabilities,
      allowedCapabilities: Set<AgentCapability>,
      expectedGrantRevision: UInt64,
      directAccess: [UUID: AgentNoteAccessLevel],
      folderAccess: [UUID: AgentFolderAccessLevel],
      allowsEventObservation: Bool? = nil
    ) -> AgentProfileCapabilities {
      var grants = baseline.grants
      for noteID in directAccess.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
        let draftLevel = directAccess[noteID] ?? .off
        guard draftLevel != explicitNoteAccess(for: noteID, profile: baseline) else {
          continue
        }
        grants.removeAll { grant in
          if case let .note(grantedNoteID) = grant.scope {
            return grantedNoteID == noteID
          }
          return false
        }
        if let authority = draftLevel.authority {
          grants.append(
            AgentResourceGrant(scope: .note(noteID: noteID), authority: authority)
          )
        }
      }
      for folderID in folderAccess.keys.sorted(by: { $0.uuidString < $1.uuidString }) {
        let draftIncludesFutureNotes =
          folderAccess[folderID] == .includingFutureNotes
        let baselineIncludesFutureNotes = baseline.grants.contains { grant in
          guard case let .folderIncludingFutureNotes(grantedFolderID) = grant.scope
          else { return false }
          return grantedFolderID == folderID && grant.authority.allows(.read)
        }
        guard draftIncludesFutureNotes != baselineIncludesFutureNotes else {
          continue
        }
        grants.removeAll { grant in
          if case let .folderIncludingFutureNotes(grantedFolderID) = grant.scope {
            return grantedFolderID == folderID
          }
          return false
        }
        if draftIncludesFutureNotes {
          grants.append(
            AgentResourceGrant(
              scope: .folderIncludingFutureNotes(folderID: folderID),
              authority: .write
            )
          )
        }
      }
      return AgentProfileCapabilities(
        profileID: baseline.profileID,
        grantRevision: expectedGrantRevision + 1,
        allowedCapabilities: allowedCapabilities,
        grants: grants,
        allowsEventObservation: allowsEventObservation ?? baseline.allowsEventObservation
      )
    }

    static func capabilityReplacementIfChanged(
      baseline: AgentProfileCapabilities,
      allowedCapabilities: Set<AgentCapability>,
      expectedGrantRevision: UInt64,
      directAccess: [UUID: AgentNoteAccessLevel],
      folderAccess: [UUID: AgentFolderAccessLevel],
      allowsEventObservation: Bool? = nil
    ) -> AgentProfileCapabilities? {
      let replacement = capabilityReplacement(
        baseline: baseline,
        allowedCapabilities: allowedCapabilities,
        expectedGrantRevision: expectedGrantRevision,
        directAccess: directAccess,
        folderAccess: folderAccess,
        allowsEventObservation: allowsEventObservation
      )
      guard
        replacement.allowedCapabilities != baseline.allowedCapabilities
          || replacement.grants != baseline.grants
          || replacement.allowsEventObservation != baseline.allowsEventObservation
      else { return nil }
      return replacement
    }

    static func noteAccessReplacement(
      noteID: UUID,
      level: AgentNoteAccessLevel,
      baseline: AgentProfileCapabilities
    ) -> AgentProfileCapabilities {
      var grants = baseline.grants.filter { grant in
        if case let .note(grantedNoteID) = grant.scope {
          return grantedNoteID != noteID
        }
        return true
      }
      if let authority = level.authority {
        grants.append(
          AgentResourceGrant(scope: .note(noteID: noteID), authority: authority)
        )
      }
      return AgentProfileCapabilities(
        profileID: baseline.profileID,
        grantRevision: baseline.grantRevision + 1,
        allowedCapabilities: baseline.allowedCapabilities,
        grants: grants,
        allowsEventObservation: baseline.allowsEventObservation
      )
    }

    static func isNoteAccessInherited(
      for noteID: UUID,
      profile: AgentProfileCapabilities,
      workspace: Workspace
    ) -> Bool {
      guard
        let note = workspace.notes.first(where: { $0.id == noteID }),
        let folderID = note.folderID,
        workspace.folders.contains(where: { $0.id == folderID })
      else { return false }
      return profile.grants.contains { grant in
        guard case let .folderIncludingFutureNotes(grantedFolderID) = grant.scope
        else { return false }
        return grantedFolderID == folderID && grant.authority.allows(.read)
      }
    }

    static func canEditNoteAccess(
      for noteID: UUID,
      profile: AgentProfileCapabilities,
      workspace: Workspace
    ) -> Bool {
      !isNoteAccessInherited(
        for: noteID,
        profile: profile,
        workspace: workspace
      )
    }

    static func noteAccessRowState(
      for noteID: UUID,
      profileID: UUID,
      baselineCapabilities: [UUID: AgentProfileCapabilities],
      workspace: Workspace
    ) -> AgentNoteAccessRowState {
      guard let baseline = baselineCapabilities[profileID] else {
        return .unavailable
      }
      return isNoteAccessInherited(
        for: noteID,
        profile: baseline,
        workspace: workspace
      ) ? .inheritedFolder : .editable
    }

    static func canEditNoteAccess(
      for noteID: UUID,
      profileID: UUID,
      baselineCapabilities: [UUID: AgentProfileCapabilities],
      workspace: Workspace
    ) -> Bool {
      noteAccessRowState(
        for: noteID,
        profileID: profileID,
        baselineCapabilities: baselineCapabilities,
        workspace: workspace
      ) == .editable
    }

    static func snapshotActiveProfiles(
      _ profiles: [AgentIntegrationProfile]
    ) -> [AgentIntegrationProfile] {
      profiles.filter { !$0.isRevoked }
    }

    static func noteAccessReplacementIfEditable(
      noteID: UUID,
      level: AgentNoteAccessLevel,
      baseline: AgentProfileCapabilities,
      workspace: Workspace
    ) -> AgentProfileCapabilities? {
      guard canEditNoteAccess(
        for: noteID,
        profile: baseline,
        workspace: workspace
      ) else { return nil }
      return noteAccessReplacement(
        noteID: noteID,
        level: level,
        baseline: baseline
      )
    }

    static func noteAccessReplacementIfContextUnchanged(
      noteID: UUID,
      level: AgentNoteAccessLevel,
      baseline: AgentProfileCapabilities,
      baselineWorkspace: Workspace,
      capturedContext: AgentNoteAccessContext,
      currentWorkspace: Workspace
    ) -> AgentProfileCapabilities? {
      guard noteAccessContextIsUnchanged(
        noteID: noteID,
        captured: capturedContext,
        workspace: currentWorkspace
      ) else { return nil }
      return noteAccessReplacementIfEditable(
        noteID: noteID,
        level: level,
        baseline: baseline,
        workspace: baselineWorkspace
      )
    }

    static func folderAccess(
      for folderID: UUID,
      profile: AgentProfileCapabilities,
      workspace: Workspace
    ) -> AgentFolderAccessLevel {
      guard workspace.folders.contains(where: { $0.id == folderID }) else {
        return .off
      }
      if profile.grants.contains(where: {
        if case let .folderIncludingFutureNotes(grantedFolderID) = $0.scope {
          return grantedFolderID == folderID && $0.authority.allows(.read)
        }
        return false
      }) {
        return .includingFutureNotes
      }
      return .off
    }

    static func noteAccessAccessibilityLabel(
      _ level: AgentNoteAccessLevel
    ) -> String {
      let title = level == .off ? "None" : level.title
      return "Agent access: \(title)"
    }

    private static let emptySummary = ProfileSummary(
      summary: noToolsOrNotesGranted,
      scopeSummary: noToolsOrNotesGranted,
      toolsSummary: "No tools",
      accessibilityLabel: "Agent capabilities: \(noToolsOrNotesGranted)",
      futureFolderSummaries: []
    )
  }

  struct AgentCapabilityEditorView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fleckThemeSnapshot) private var theme
    @Environment(\.fleckChromeAppearance) private var chromeAppearance
    @Environment(\.fleckUIFont) private var uiFont
    @Environment(\.dynamicTypeSize) private var typeSize
    let profile: AgentIntegrationProfile
    let capabilities: AgentProfileCapabilities
    @State private var allowedCapabilities: Set<AgentCapability>
    @State private var allowsEventObservation: Bool
    @State private var baselineCapabilities: AgentProfileCapabilities
    @State private var expectedGrantRevision: UInt64
    @State private var directAccess: [UUID: AgentNoteAccessLevel] = [:]
    @State private var folderAccess: [UUID: AgentFolderAccessLevel] = [:]
    @State private var materializedDirectAccess: [UUID: AgentNoteAccessLevel] = [:]
    @State private var selectedLegacyNoteIDs: Set<UUID> = []
    @State private var pendingFutureFolderID: UUID?
    @State private var errorMessage: String?
    @State private var showsObservationHelp = false

    init(profile: AgentIntegrationProfile, capabilities: AgentProfileCapabilities) {
      self.profile = profile
      self.capabilities = capabilities
      _allowedCapabilities = State(initialValue: capabilities.allowedCapabilities)
      _allowsEventObservation = State(initialValue: capabilities.allowsEventObservation)
      _baselineCapabilities = State(initialValue: capabilities)
      _expectedGrantRevision = State(initialValue: capabilities.grantRevision)
    }

    private var darkSolid: Bool {
      SettingsPaperStyle.applies(theme: theme, chromeAppearance: chromeAppearance)
    }

    var body: some View {
      Group {
        if darkSolid {
          paperEditor
        } else {
          standardEditor
        }
      }
      .onAppear(perform: loadDraft)
      .confirmationDialog(
        futureFolderConfirmationTitle,
        isPresented: Binding(
          get: { pendingFutureFolderID != nil },
          set: { if !$0 { pendingFutureFolderID = nil } }
        ),
        titleVisibility: darkSolid ? .visible : .automatic
      ) {
        Button("Allow Future Notes") {
          if let folderID = pendingFutureFolderID {
            let restored = AgentCapabilityPresentation.restoreMaterializedCurrentFolderNotes(
              folderID: folderID,
              workspace: appState.workspace,
              directAccess: directAccess,
              materializedAccess: materializedDirectAccess
            )
            directAccess = restored.directAccess
            materializedDirectAccess = restored.materializedAccess
            folderAccess[folderID] = .includingFutureNotes
          }
          pendingFutureFolderID = nil
        }
        Button("Cancel", role: .cancel) {
          pendingFutureFolderID = nil
        }
      } message: {
        if darkSolid {
          Text(AgentCapabilityPresentation.futureFolderConfirmationMessage
            + " Save applies Read & Write, including to future notes.")
        }
      }
    }

    private var futureFolderConfirmationTitle: String {
      guard darkSolid else { return AgentCapabilityPresentation.futureFolderConfirmationMessage }
      guard let id = pendingFutureFolderID,
        let folder = appState.workspace.folders.first(where: { $0.id == id })
      else { return "Include future notes?" }
      return "Include future notes in \(folder.name)?"
    }

    private var standardEditor: some View {
      Form {
        Section("Tools") {
          capabilityToggle(.listNotes, title: "List and discover notes")
          capabilityToggle(.readNotes, title: "Read notes and tasks")
          capabilityToggle(.writeNotes, title: "Edit notes and tasks")
          capabilityToggle(.undoChanges, title: "Undo changes")
        }

        Section("Event observation") {
          Toggle("Allow event observation", isOn: $allowsEventObservation)
            .accessibilityHint(
              "Allows this profile to request event subscriptions. Each subscription still needs your separate approval."
            )
          Text(AgentEventOwnerPresentation.observationPermissionDescription)
            .font(.caption)
            .foregroundStyle(.secondary)
        }

        Section("Direct notes") {
          if appState.workspace.notes.isEmpty {
            Text("No notes")
              .foregroundStyle(.secondary)
          } else {
            ForEach(appState.workspace.notes) { note in
              Picker(note.displayTitle, selection: directBinding(for: note.id)) {
                ForEach(AgentNoteAccessLevel.allCases, id: \.self) { level in
                  Text(level.title).tag(level)
                }
              }
              .accessibilityValue(
                AgentCapabilityPresentation.noteAccessAccessibilityLabel(
                  directAccess[note.id] ?? .off
                )
              )
              .pickerStyle(.segmented)
            }
          }
        }

        Section("Folders") {
          if appState.workspace.folders.isEmpty {
            Text("No folders")
              .foregroundStyle(.secondary)
          } else {
            ForEach(appState.workspace.folders, id: \.id) { folder in
              Picker(folder.name, selection: folderBinding(for: folder.id)) {
                ForEach(AgentFolderAccessLevel.allCases, id: \.self) { level in
                  Text(level.title).tag(level)
                }
              }
              if folderAccess[folder.id] == .includingFutureNotes {
                Text(
                  AgentCapabilityPresentation.futureFolderSummary(
                    folderName: folder.name
                  )
                )
                .font(.caption)
                .foregroundStyle(.secondary)
              }
            }
          }
        }

        if !appState.agentCapabilityState.unassignedLegacyNoteIDs.isEmpty {
          Section(AgentCapabilityPresentation.unassignedLegacySharesLabel) {
            legacyControls
          }
        }

        if let errorMessage {
          Text(errorMessage)
            .font(.caption)
            .foregroundStyle(theme.color(.error))
        }

        HStack {
          Spacer()
          Button("Cancel") { dismiss() }
          Button("Save") { save() }
            .keyboardShortcut(.defaultAction)
        }
      }
      .formStyle(.grouped)
      .frame(minWidth: 520, minHeight: 520)
    }

    private var paperEditor: some View {
      VStack(alignment: .leading, spacing: 0) {
        VStack(alignment: .leading, spacing: 3) {
          paperText("Edit Capabilities", size: 18, weight: .semibold)
            .accessibilityAddTraits(.isHeader)
          paperText("\(AgentProfilesPresentation.title(profile)) · Local profile", size: 12)
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
        }
        .frame(maxWidth: .infinity, minHeight: 77, alignment: .leading)
        .padding(.horizontal, 23)
        SettingsPaperRowSeparator()
        ScrollView {
          VStack(alignment: .leading, spacing: 14) {
            paperDirectNotes
            paperFolders
            paperTools
            paperObservation
            if !appState.agentCapabilityState.unassignedLegacyNoteIDs.isEmpty {
              paperSection(AgentCapabilityPresentation.unassignedLegacySharesLabel) {
                VStack(alignment: .leading, spacing: 8) {
                  legacyControls
                }
                .padding(12)
              }
            }
          }
          .padding(.horizontal, 23)
          .padding(.vertical, 16)
        }
        SettingsPaperRowSeparator()
        VStack(alignment: .leading, spacing: 8) {
          if let errorMessage {
            paperText(errorMessage, size: 12)
              .foregroundStyle(theme.color(.error))
          }
          HStack(spacing: 8) {
            Spacer(minLength: 0)
            Button("Cancel") { dismiss() }
              .buttonStyle(AgentSettingsPaperButton(width: 72))
              .keyboardShortcut(.cancelAction)
            Button("Save") { save() }
              .buttonStyle(AgentSettingsPaperButton(width: 72, primary: true))
              .keyboardShortcut(.defaultAction)
          }
        }
        .padding(.horizontal, 23)
        .padding(.vertical, 12)
        .background(AgentSettingsPaper.sheetFooter(theme))
      }
      .foregroundStyle(SettingsPaperStyle.title(theme))
      .frame(width: 594)
      .frame(minHeight: 420, idealHeight: 552, maxHeight: 552)
      .background(AgentSettingsPaper.sheetFill(theme))
    }

    private var paperDirectNotes: some View {
      paperSection("Direct notes") {
        if appState.workspace.notes.isEmpty {
          paperEmpty("No notes")
        } else {
          LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(appState.workspace.notes.enumerated()), id: \.element.id) { index, note in
              if index > 0 { SettingsPaperRowSeparator() }
              paperEditorRow(height: 49) {
                VStack(alignment: .leading, spacing: 2) {
                  paperText(note.displayTitle, size: 13)
                  paperText(noteDetail(folderID: note.folderID, noteID: note.id), size: 11)
                    .foregroundStyle(SettingsPaperStyle.secondary(theme))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                SettingsPaperSegmentPicker(
                  title: note.displayTitle, selection: directBinding(for: note.id),
                  options: AgentNoteAccessLevel.allCases.map { level in
                    let width: CGFloat = switch level { case .off: 44; case .read: 53; case .write: 102 }
                    return (level, level.title, width)
                  }
                )
                .accessibilityValue(
                  AgentCapabilityPresentation.noteAccessAccessibilityLabel(directAccess[note.id] ?? .off)
                )
              }
            }
          }
        }
      }
    }

    private var paperFolders: some View {
      VStack(alignment: .leading, spacing: 6) {
        paperSection("Folders") {
          if appState.workspace.folders.isEmpty {
            paperEmpty("No folders")
          } else {
            LazyVStack(alignment: .leading, spacing: 0) {
              ForEach(Array(appState.workspace.folders.enumerated()), id: \.element.id) { index, folder in
                if index > 0 { SettingsPaperRowSeparator() }
                paperEditorRow(height: 47) {
                  paperText(folder.name, size: 13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                  paperFolderPicker(name: folder.name, selection: folderBinding(for: folder.id))
                }
                if folderAccess[folder.id] == .includingFutureNotes {
                  paperText(AgentCapabilityPresentation.futureFolderSummary(folderName: folder.name), size: 11)
                    .foregroundStyle(SettingsPaperStyle.secondary(theme))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 7)
                }
              }
            }
          }
        }
        if !appState.workspace.folders.isEmpty {
          paperText(folderAccessDetail, size: 11)
            .foregroundStyle(SettingsPaperStyle.secondary(theme))
            .frame(minHeight: 16, alignment: .leading)
        }
      }
    }

    private func paperFolderPicker(name: String, selection: Binding<AgentFolderAccessLevel>) -> some View {
      let picker = Picker(name, selection: selection) {
        ForEach(AgentFolderAccessLevel.allCases, id: \.self) { level in
          Text(level.title).tag(level)
        }
      }
      .labelsHidden()
      return Group {
        if typeSize.isAccessibilitySize {
          picker.pickerStyle(.menu)
        } else {
          SettingsPaperSegmentPicker(
            title: name, selection: selection,
            options: AgentFolderAccessLevel.allCases.map { level in
              let width: CGFloat = switch level {
              case .off: 38
              case .currentNotes: 116
              case .includingFutureNotes: 150
              }
              return (level, level.title, width)
            }
          )
        }
      }
    }

    private var folderAccessDetail: String {
      if folderAccess.values.contains(.currentNotes) {
        return "Adds Read & Write to current notes only."
      }
      return baselineCapabilities.grants.isEmpty
        ? "Choose current notes or also include notes added later."
        : "Current notes only saves individual grants, not ongoing folder access."
    }

    private var paperTools: some View {
      let layout = typeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
        : AnyLayout(HStackLayout(spacing: 32))
      return paperSection("Tools") {
        VStack(spacing: 0) {
          layout {
            paperSwitch(.listNotes, title: "List and discover notes")
            paperSwitch(.readNotes, title: "Read notes and tasks")
          }
          .padding(.horizontal, 12)
          SettingsPaperRowSeparator()
          layout {
            paperSwitch(.writeNotes, title: "Edit notes and tasks")
            paperSwitch(.undoChanges, title: "Undo changes")
          }
          .padding(.horizontal, 12)
        }
      }
    }

    private var paperObservation: some View {
      let description = AgentEventOwnerPresentation.observationPermissionDescription
      return HStack(spacing: 8) {
        paperText("Allow event observation", size: 12)
          .accessibilityHidden(true)
        Button {
          showsObservationHelp.toggle()
        } label: {
          Image(systemName: "info.circle")
            .font(.system(size: 14))
            .frame(width: 22, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("About event observation")
        .help(description)
        .popover(isPresented: $showsObservationHelp, arrowEdge: .bottom) {
          Text(description)
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 280, alignment: .leading)
            .padding(12)
            .onExitCommand { showsObservationHelp = false }
        }
        Spacer(minLength: 4)
        Toggle("Allow event observation", isOn: $allowsEventObservation)
          .labelsHidden()
          .toggleStyle(.switch)
          .controlSize(.small)
          .tint(AgentSettingsPaper.primary(theme))
          .accessibilityHint(description)
      }
      .padding(.trailing, 12)
      .frame(minHeight: 32, alignment: .leading)
    }

    private func paperSwitch(_ capability: AgentCapability, title: String) -> some View {
      HStack(spacing: 8) {
        paperText(title, size: 12)
          .accessibilityHidden(true)
        Spacer(minLength: 0)
        capabilityToggle(capability, title: title)
          .labelsHidden()
          .toggleStyle(.switch)
          .tint(AgentSettingsPaper.primary(theme))
          .controlSize(.small)
          .accessibilityLabel(title)
      }
      .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
    }

    private func paperSection<V: View>(_ title: String, @ViewBuilder content: () -> V) -> some View {
      VStack(alignment: .leading, spacing: 6) {
        paperText(title, size: 13, weight: .semibold)
          .frame(minHeight: 18, alignment: .leading)
          .accessibilityAddTraits(.isHeader)
        content()
          .frame(maxWidth: .infinity, alignment: .leading)
          .settingsPaperCard()
      }
    }

    private func paperEditorRow<V: View>(height: CGFloat, @ViewBuilder content: () -> V) -> some View {
      let layout = typeSize.isAccessibilitySize
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
        : AnyLayout(HStackLayout(spacing: 12))
      return layout { content() }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(minHeight: height, alignment: .leading)
    }

    private func paperEmpty(_ title: String) -> some View {
      paperText(title, size: 12)
        .foregroundStyle(SettingsPaperStyle.secondary(theme))
        .padding(12)
    }

    private func paperText(_ title: String, size: CGFloat, weight: Font.Weight = .regular) -> some View {
      Text(title)
        .font(uiFont.font(size: SettingsPaperStyle.scaled(size, for: typeSize), weight: weight))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func noteDetail(folderID: UUID?, noteID: UUID) -> String {
      let location = folderID.flatMap { id in
        appState.workspace.folders.first(where: { $0.id == id })
      }.map { "In \($0.name)" } ?? "No folder"
      let saved = AgentCapabilityPresentation.explicitNoteAccess(for: noteID, profile: baselineCapabilities)
      if saved != .off && saved != (directAccess[noteID] ?? .off) {
        return "\(location) · was \(saved.title)"
      }
      return location
    }

    @ViewBuilder
    private var legacyControls: some View {
      ForEach(
        appState.agentCapabilityState.unassignedLegacyNoteIDs.sorted { $0.uuidString < $1.uuidString },
        id: \.self
      ) { noteID in
        if let note = appState.workspace.notes.first(where: { $0.id == noteID }) {
          Toggle(note.displayTitle, isOn: legacyBinding(for: noteID))
        }
      }
      Button("Assign Selected Shares") {
        assignSelectedLegacyShares()
      }
      .disabled(selectedLegacyNoteIDs.isEmpty)
    }

    private func capabilityToggle(
      _ capability: AgentCapability,
      title: String
    ) -> some View {
      Toggle(
        title,
        isOn: Binding(
          get: { allowedCapabilities.contains(capability) },
          set: { enabled in
            if enabled {
              allowedCapabilities.insert(capability)
            } else {
              allowedCapabilities.remove(capability)
            }
          }
        )
      )
    }

    private func directBinding(for noteID: UUID) -> Binding<AgentNoteAccessLevel> {
      Binding(
        get: { directAccess[noteID] ?? .off },
        set: {
          directAccess[noteID] = $0
          materializedDirectAccess.removeValue(forKey: noteID)
        }
      )
    }

    private func folderBinding(for folderID: UUID) -> Binding<AgentFolderAccessLevel> {
      Binding(
        get: { folderAccess[folderID] ?? .off },
        set: { level in
          switch level {
          case .includingFutureNotes:
            pendingFutureFolderID = folderID
          case .currentNotes:
            let materialized = AgentCapabilityPresentation.materializeCurrentFolderNotes(
              folderID: folderID,
              workspace: appState.workspace,
              directAccess: directAccess,
              materializedAccess: materializedDirectAccess
            )
            directAccess = materialized.directAccess
            materializedDirectAccess = materialized.materializedAccess
            folderAccess[folderID] = .currentNotes
          case .off:
            let restored = AgentCapabilityPresentation.restoreMaterializedCurrentFolderNotes(
              folderID: folderID,
              workspace: appState.workspace,
              directAccess: directAccess,
              materializedAccess: materializedDirectAccess
            )
            directAccess = restored.directAccess
            materializedDirectAccess = restored.materializedAccess
            folderAccess[folderID] = level
          }
        }
      )
    }

    private func legacyBinding(for noteID: UUID) -> Binding<Bool> {
      Binding(
        get: { selectedLegacyNoteIDs.contains(noteID) },
        set: { selected in
          if selected {
            selectedLegacyNoteIDs.insert(noteID)
          } else {
            selectedLegacyNoteIDs.remove(noteID)
          }
        }
      )
    }

    private func loadDraft() {
      guard directAccess.isEmpty, folderAccess.isEmpty else { return }
      for note in appState.workspace.notes {
        let level = AgentCapabilityPresentation.explicitNoteAccess(
          for: note.id,
          profile: baselineCapabilities
        )
        if level != .off { directAccess[note.id] = level }
      }
      for folder in appState.workspace.folders {
        let level = AgentCapabilityPresentation.folderAccess(
          for: folder.id,
          profile: baselineCapabilities,
          workspace: appState.workspace
        )
        if level != .off { folderAccess[folder.id] = level }
      }
    }

    private func replacement() -> AgentProfileCapabilities? {
      AgentCapabilityPresentation.capabilityReplacementIfChanged(
        baseline: baselineCapabilities,
        allowedCapabilities: allowedCapabilities,
        expectedGrantRevision: expectedGrantRevision,
        directAccess: directAccess,
        folderAccess: folderAccess,
        allowsEventObservation: allowsEventObservation
      )
    }

    private func save() {
      errorMessage = nil
      guard let replacement = replacement() else {
        dismiss()
        return
      }
      Task { @MainActor in
        switch await appState.updateAgentCapabilities(
          replacement,
          expectedGrantRevision: expectedGrantRevision
        ) {
        case .succeeded:
          dismiss()
        case .revisionConflict:
          errorMessage = AgentCapabilityPresentation.conflictMessage
        case .failed:
          errorMessage = "Could not update Agent capabilities. Try again."
        }
      }
    }

    private func assignSelectedLegacyShares() {
      let selected = selectedLegacyNoteIDs
      Task { @MainActor in
        switch await appState.assignUnassignedLegacyNotes(
          selected,
          to: baselineCapabilities.profileID,
          expectedGrantRevision: expectedGrantRevision
        ) {
        case .succeeded:
          if let updated = appState.capabilityProfile(baselineCapabilities.profileID) {
            baselineCapabilities = updated
            expectedGrantRevision = updated.grantRevision
          }
          materializedDirectAccess = AgentCapabilityPresentation.rebaseMaterializedAccess(
            assignedNoteIDs: selected,
            materializedAccess: materializedDirectAccess
          )
          for noteID in selected {
            directAccess[noteID] = .write
          }
          selectedLegacyNoteIDs.removeAll()
        case .revisionConflict:
          errorMessage = AgentCapabilityPresentation.conflictMessage
        case .failed:
          errorMessage = "Could not assign legacy Agent shares. Try again."
        }
      }
    }
  }

#endif
