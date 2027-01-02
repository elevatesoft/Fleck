#if os(macOS)
  import AppKit
  import Combine
  import Foundation
  import FleckCore
  import ServiceManagement

  enum AgentCapabilitySaveResult {
    case succeeded
    case revisionConflict
    case failed
  }

  enum AgentNoteAccessSaveResult: Equatable {
    case succeeded
    case revisionConflict
    case contextChanged
    case failed
  }

  struct NoteFileReferencePresentation: Equatable, Identifiable {
    let reference: NoteFileReference
    let url: URL?
    let isAvailable: Bool

    var id: UUID { reference.id }
    var filename: String { reference.cachedFilename }
  }

  @MainActor
  final class AppState: ObservableObject, DictationSaving, AgentWorkspaceStateAccess {
    typealias SaveOperation =
      @Sendable (
        Workspace,
        AppPreferences,
        [Note],
        UInt64
      ) async throws -> LocalStoreSnapshotWriteResult
    typealias LegacySaveOperation =
      @Sendable (
        Workspace,
        AppPreferences,
        [Note]
      ) async throws -> Void
    typealias LoadTrashOperation = @Sendable () async throws -> [TrashedNote]
    typealias LoadAgentActivityOperation = @Sendable (Workspace) async -> [AgentActivityRecord]
    typealias BeforeSaveOperation = @Sendable () async -> Void
    typealias AgentProfileProvisionOperation =
      @Sendable (UUID, Data) async throws -> Void
    typealias AgentProfileDisconnectOperation =
      @Sendable (UUID) async throws -> Void
    typealias RestoreOperation =
      @Sendable (
        TrashedNote,
        Workspace,
        AppPreferences,
        UInt64
      ) async throws -> LocalStore.RestoreOutcome
    typealias AgentCapabilityBatchReplaceOperation =
      @Sendable (
        [(profile: AgentProfileCapabilities, expectedGrantRevision: UInt64)],
        [UUID: UInt64]
      ) async throws -> AgentCapabilityState

    enum SaveStatus: Equatable {
      case idle
      case saving
      case saved
    }

    private enum SaveErrorOwner: Equatable {
      case persistence
      case folder(id: UUID?)
      case dictationHistoryRetry(captureID: UUID)
      case trash
      case unavailableNoteLink
    }

    @QuietlyPublished var workspace = Workspace() {
      didSet {
        if cachedSharedNoteIDs != nil || agentActivityRefreshTask != nil,
          !workspace.notes.elementsEqual(oldValue.notes, by: {
            $0.id == $1.id && $0.folderID == $1.folderID
          }) || !workspace.folders.elementsEqual(oldValue.folders, by: { $0.id == $1.id })
        {
          cachedSharedNoteIDs = nil
          agentActivityWorkspaceGeneration &+= 1
        }
        let notesChanged = workspace.notes != oldValue.notes
        let selectionChanged = workspace.selectedNoteID != oldValue.selectedNoteID
        let foldersChanged = notesChanged ? false : workspace.folders != oldValue.folders
        let ledgerChanged = (notesChanged || foldersChanged)
          ? false : workspace.dictationFilingLedger != oldValue.dictationFilingLedger
        if notesChanged || selectionChanged || foldersChanged || ledgerChanged {
          persistenceGeneration += 1
          if (notesChanged || foldersChanged || ledgerChanged) && !isDictationWorkspaceWrite {
            dictationWorkspaceGeneration &+= 1
          }
        }
      }
    }
    private var quietWorkspacePublication: Task<Void, Never>?
    private var quietWorkspaceHoldStart: ContinuousClock.Instant?
    var quietWorkspaceHold: (pause: Duration, limit: Duration) = (.milliseconds(400), .seconds(10))
    var vocabularyLearning: VocabularyLearningMonitor? {
    didSet { vocabularyLearning?.isEnabled = preferences.suggestVocabularyFromEdits }
  }
    private var quietHeldRevision: (noteID: UUID, revision: UInt64)?
    private(set) var quietlyAnnouncedRevision: (noteID: UUID, revision: UInt64)?
    @Published var preferences = AppPreferences() {
      didSet {
        if !preferences.showAgentUpdateBanners {
          agentBannerPresentation = nil
        }
        vocabularyLearning?.isEnabled = preferences.suggestVocabularyFromEdits
        if preferences.theme != oldValue.theme {
          let reduceMotion = AppMotion.isReduced(
            system: reduceMotionProvider(),
            app: preferences.reduceMotionInFleck
          )
          if suppressesAppearanceCrossfade || !hasFinishedInitialLoad {
            applyApplicationAppearance()
          } else {
            FleckAppearanceTransition.crossfade(reduceMotion: reduceMotion) {
              self.applyApplicationAppearance()
            }
          }
        } else if preferences.colorTheme != oldValue.colorTheme
          || preferences.notesSolidTheme != oldValue.notesSolidTheme
        {
          if hasFinishedInitialLoad {
            let reduceMotion = AppMotion.isReduced(
              system: reduceMotionProvider(),
              app: preferences.reduceMotionInFleck
            )
            FleckAppearanceTransition.crossfade(reduceMotion: reduceMotion) {
              self.refreshThemeSnapshot()
            }
          } else {
            refreshThemeSnapshot()
          }
        } else if preferences.chromeAppearance != oldValue.chromeAppearance, hasFinishedInitialLoad {
          let reduceMotion = AppMotion.isReduced(
            system: reduceMotionProvider(),
            app: preferences.reduceMotionInFleck
          )
          FleckAppearanceTransition.crossfade(reduceMotion: reduceMotion)
        }
        if preferences != oldValue {
          persistenceGeneration += 1
        }
      }
    }
    @Published private(set) var themeSnapshot = FleckThemeSnapshot.resolve(
      colorTheme: .monochrome,
      mode: .system,
      systemAppearance: .light,
      reduceTransparency: false,
      increasedContrast: false
    )
    @Published private(set) var notesGlassBackgroundImage: CGImage?
    let notesBackgroundPreview = NotesBackgroundPreview()
    @Published private(set) var isUpdatingNotesGlassBackground = true
    @Published var saveError: String? {
      didSet { saveErrorDidChange() }
    }
    @Published private(set) var selectedNoteFileReferences: [NoteFileReferencePresentation] = []
    @Published private(set) var noteFileReferenceError: String?
    @Published private(set) var startupMigrationError: FleckProductMigrationError?
    /// No view reads the save status (the Notes surface observes `saveFeedback`), so changing it
    /// must not re-render every view that observes the workspace.
    @QuietlyPublished(announcesChanges: false) private(set) var saveStatus = SaveStatus.idle
    let saveFeedback: SaveFeedbackPresentation
    @Published private(set) var initialSnapshotSource: LocalStoreSnapshotSource?
    @QuietlyPublished private(set) var trashedNotes: [TrashedNote] = [] {
      didSet { trashRevision &+= 1 }
    }
    private var trashRevision: UInt64 = 0
    @Published private(set) var latestAgentFeedback: AgentChangeFeedback?
    @Published private(set) var agentProfiles: [AgentIntegrationProfile] = [] {
      didSet {
        if cachedSharedNoteIDs != nil,
          !agentProfiles.elementsEqual(oldValue, by: { $0.id == $1.id && $0.isRevoked == $1.isRevoked })
        {
          cachedSharedNoteIDs = nil
        }
      }
    }
    @Published private(set) var cursorSetupStatus = CursorSetupStatus.idle
    @Published private(set) var visualStudioCodeSetupStatus = AgentInstallSetupStatus.idle
    @Published private(set) var cursorApplicationUnavailable = false
    @Published private(set) var agentConnectionPromptStatus = AgentConnectionPromptStatus.idle
    @Published private(set) var agentActivity: [AgentActivityRecord] = []
    @Published private(set) var agentEventSubscriptions: [AgentEventOwnerSummary] = []
    @Published var agentEventMonitoringError: String?
    @Published private(set) var agentPrivateNoteIDs: Set<UUID> = []
    @Published private(set) var agentPrivateFolderIDs: Set<UUID> = []
    @Published private(set) var agentBannerPresentation: AgentBannerPresentation?
    let agentActivityIndicator = AgentActivityIndicatorPresentation()
    @Published private(set) var isAgentConnectorInstalled = false
    @Published private(set) var agentConnectorLifecycleStatus =
      AgentConnectorLifecycleStatus.pending
    @Published private(set) var agentCapabilityState = AgentCapabilityState(
      profiles: [:],
      unassignedLegacyNoteIDs: []
    ) {
      didSet {
        cachedSharedNoteIDs = nil
        if oldValue.privacyPolicy != agentCapabilityState.privacyPolicy {
          agentActivityPrivacyGeneration &+= 1
        }
      }
    }
    private var cachedSharedNoteIDs: Set<UUID>?
    @Published var agentCleanupError: String?
    private(set) var persistenceGeneration: UInt64 = 0
    private(set) var dictationWorkspaceGeneration: UInt64 = 0
    private(set) var lastBodyEdit: (noteID: UUID, generation: UInt64)?
    private(set) var hasFinishedInitialLoad = false
    private(set) var isAgentWorkspaceAvailable = false
    private(set) var agentCommitProofs: [AgentWorkspaceCommitProof] = []
    private var lastCommittedPersistenceGeneration: UInt64?
    private var presentationPendingGeneration: UInt64?
    private var pendingHumanNoteSave: PendingHumanNoteSave?
    var isPersistenceBlocked: Bool { startupMigrationError != nil }
    private var noteSaveAnalytics: UsageAnalytics { usageAnalytics ?? UsageAnalytics.shared }

    private let store: LocalStore
    private let notesGlassBackgroundStore: NotesGlassBackgroundStore
    private let usageAnalytics: UsageAnalytics?
    private let reduceMotionProvider: @MainActor () -> Bool
    /// Set while a surface runs its own theme reveal (the onboarding flow), so the app-wide
    /// appearance crossfade does not double up on it.
    var suppressesAppearanceCrossfade = false
    let inlineNoteImageStore: InlineNoteImageStore
    private let noteFileReferenceStore: NoteFileReferenceStore?
    private let snapshotWriter: LocalStoreSnapshotWriter
    private let saveOperation: SaveOperation
    private let beforeSaveOperation: BeforeSaveOperation?
    private let loadTrashOperation: LoadTrashOperation
    let agentProfileStore: AgentProfileStore
    let agentActivityStore: AgentActivityStore
    @Published private(set) var selectedNoteRevealCount = 0
    @Published private(set) var historyNoteRevealCount = 0
    private let loadAgentActivityOperation: LoadAgentActivityOperation
    private var agentActivityRefreshTask: Task<Void, Never>?
    private var agentActivityWorkspaceGeneration: UInt64 = 0
    private var agentActivityPrivacyGeneration: UInt64 = 0
    private var agentActivityRequestGeneration: UInt64 = 0
    let agentCapabilityStore: AgentCapabilityStore
    let agentCapabilityAuthority: any AgentCapabilityAuthorizing
    private let agentEventMonitoringRuntime: AgentEventMonitoringRuntime?
    private let agentProfileProvisionOperation: AgentProfileProvisionOperation
    private let agentProfileDisconnectOperation: AgentProfileDisconnectOperation
    private let restoreOperation: RestoreOperation
    private let replaceAgentCapabilitiesOperation:
      AgentCapabilityBatchReplaceOperation
    private let prepareAgentInstallConnector: (@MainActor () async throws -> URL)?
    private let prepareAgentConnectorOperation: (@MainActor () async throws -> URL)?
    private let automaticallyPreparesAgentConnector: Bool
    private let openAgentInstallPrompt: (@MainActor (AgentInstallClient, URL) async -> Bool)?
    private lazy var cursorSetupFlow = makeAgentInstallFlow(for: .cursor)
    private lazy var visualStudioCodeSetupFlow = makeAgentInstallFlow(for: .visualStudioCode)
    private lazy var agentConnectionPromptFlow = AgentConnectionPromptFlow(
      prepareConnector: { [weak self] in
        guard let self else { throw CursorSetupFlowError.unavailable }
        return try await self.prepareCursorHelper()
      },
      loadProfiles: { [weak self] in
        guard let self, await self.refreshAgentProfiles() else {
          throw CursorSetupFlowError.unavailable
        }
        return self.agentProfiles
      },
      createProfile: { [weak self] integration in
        guard let self,
          let profile = await self.addAgentProfile(named: integration.displayName)
        else { throw CursorSetupFlowError.unavailable }
        return profile
      },
      statusChanged: { [weak self] status in
        self?.agentConnectionPromptStatus = status
      }
    )
    private struct NoteAccessTransactionLock {
      let ownerID: UUID
      let capturedContext: AgentNoteAccessContext
      let folderID: UUID?
    }
    private struct CommittedSmartCapture: Equatable {
      let receipt: DictationInsertionReceipt
      let noteRevision: UInt64
      let folderID: UUID?
    }
    private struct RecentDictationReceipt {
      let captureID: UUID
      let receipt: DictationUndoReceipt
    }
    private final class PendingHumanNoteSave {
      let measurement: UsageAnalytics.Measurement
      let generation: UInt64
      var recordedFailure = false
      var recordedCommit = false

      init(measurement: UsageAnalytics.Measurement, generation: UInt64) {
        self.measurement = measurement
        self.generation = generation
      }
    }
    private struct SmartCaptureTransferBusy: Error {}
    private var noteAccessTransactionLocks: [UUID: NoteAccessTransactionLock] = [:]
    private var committedSmartCaptures: [UUID: CommittedSmartCapture] = [:]
    private var recentDictationReceipts: [RecentDictationReceipt] = []
    private static let recentDictationReceiptLimit = 8
    private var smartCaptureTransferNoteIDs: Set<UUID> = []
    private var smartCaptureTransferOwnerID: UUID?
    private var smartCaptureTransferWaiters: [CheckedContinuation<Void, Never>] = []
    private var pendingRestoreNoteIDs: Set<UUID> = []
    private var privacyPolicyMutationInProgress = false
    private var debouncedSaveTask: Task<Void, Error>?
    private var scheduledSaveOperationCount = 0
    private var scheduledPersistenceTaskCount = 0
    private var scheduledPersistenceTaskWaiters: [CheckedContinuation<Void, Never>] = []
    private var awaitedSaveCount = 0
    private var dictationSaveCount = 0
    private var isDictationWorkspaceWrite = false
    private var transactionOwnedSaveCount = 0
    private var activePersistCount = 0
    private var persistenceTransactionWaiters: [CheckedContinuation<Void, Never>] = []
    private var initialLoadWaiters: [CheckedContinuation<Void, Never>] = []
    private var saveStatusResetTask: Task<Void, Never>?
    private var saveErrorGeneration = UUID()
    private var saveErrorOwner: SaveErrorOwner?
    private var saveErrorOwnerGeneration: UUID?
    private var themeSystemObserver: FleckThemeSystemObserver?
    private var agentConnectorStatusGeneration: UInt64 = 0
    private var agentConnectorPreparationTask: Task<URL?, Never>?
    private var agentConnectorPreparationToken = UUID()
    private var agentConnectorPreparationRevision: UInt64 = 0
    private var pendingTrashNotes: [UUID: Note] = [:] {
      didSet {
        if pendingTrashNotes != oldValue {
          persistenceGeneration += 1
        }
      }
    }

    init(
      store: LocalStore? = nil,
      saveOperation: SaveOperation? = nil,
      saveFeedback: SaveFeedbackPresentation? = nil,
      beforeSaveOperation: BeforeSaveOperation? = nil,
      loadTrashOperation: LoadTrashOperation? = nil,
      restoreOperation: RestoreOperation? = nil,
      agentProfileStore: AgentProfileStore? = nil,
      agentActivityStore: AgentActivityStore? = nil,
      loadAgentActivityOperation: LoadAgentActivityOperation? = nil,
      agentCapabilityStore: AgentCapabilityStore? = nil,
      agentCapabilityAuthority: (any AgentCapabilityAuthorizing)? = nil,
      agentEventMonitoringRuntime: AgentEventMonitoringRuntime? = nil,
      replaceAgentCapabilities: AgentCapabilityBatchReplaceOperation? = nil,
      provisionAgentProfile: AgentProfileProvisionOperation? = nil,
      disconnectAgentProfile: AgentProfileDisconnectOperation? = nil,
      prepareAgentInstallConnector: (@MainActor () async throws -> URL)? = nil,
      prepareAgentConnector: (@MainActor () async throws -> URL)? = nil,
      automaticallyPreparesAgentConnector: Bool = false,
      openAgentInstallPrompt: (@MainActor (AgentInstallClient, URL) async -> Bool)? = nil,
      startupMigrationError: FleckProductMigrationError? = nil,
      usageAnalytics: UsageAnalytics? = nil,
      reduceMotionProvider: @escaping @MainActor () -> Bool = {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      }
    ) {
      self.usageAnalytics = usageAnalytics
      self.reduceMotionProvider = reduceMotionProvider
      let appSupport = FileManager.default.urls(
        for: .applicationSupportDirectory,
        in: .userDomainMask
      ).first!
      let canonicalRoot = appSupport.appendingPathComponent(
        FleckProductPaths.canonicalDirectoryName,
        isDirectory: true
      )
      let store = store ?? LocalStore(rootURL: canonicalRoot)
      let agentRoot = store.rootURL
      self.store = store
      notesGlassBackgroundStore = NotesGlassBackgroundStore(rootURL: agentRoot)
      inlineNoteImageStore = InlineNoteImageStore(
        rootURL: agentRoot.appendingPathComponent(
          InlineNoteImageStore.directoryName,
          isDirectory: true
        )
      )
      do {
        noteFileReferenceStore = try NoteFileReferenceStore(
          sidecarURL: agentRoot
            .appendingPathComponent("FileReferences", isDirectory: true)
            .appendingPathComponent("references.json")
        )
      } catch {
        noteFileReferenceStore = nil
        noteFileReferenceError = Self.fileReferenceMessage(for: error)
      }
      snapshotWriter = store.snapshotWriter
      self.saveOperation =
        saveOperation ?? { workspace, preferences, trashedNotes, generation in
          try await store.save(
            workspace: workspace,
            preferences: preferences,
            trashedNotes: trashedNotes,
            generation: generation
          )
        }
      self.saveFeedback = saveFeedback ?? SaveFeedbackPresentation()
      self.beforeSaveOperation = beforeSaveOperation
      self.loadTrashOperation =
        loadTrashOperation ?? {
          try await store.loadTrash()
        }
      self.restoreOperation =
        restoreOperation ?? { trashedNote, workspace, preferences, generation in
          try await store.restore(
            trashedNote,
            into: workspace,
            preferences: preferences,
            generation: generation
          )
        }
      self.agentProfileStore =
        agentProfileStore
        ?? AgentProfileStore(
          profilesURL: agentRoot
            .appendingPathComponent("AgentIntegrations", isDirectory: true)
            .appendingPathComponent("profiles.json")
        )
      let activityStore = agentActivityStore ?? AgentActivityStore(rootURL: agentRoot)
      self.agentActivityStore = activityStore
      self.loadAgentActivityOperation = loadAgentActivityOperation ?? { workspace in
        await Task.detached(priority: .utility) {
          activityStore.list(profileID: nil, visibleNoteIDs: Set(workspace.notes.map(\.id)))
        }.value
      }
      let capabilityStore =
        agentCapabilityStore
        ?? AgentCapabilityStore(
          capabilitiesURL: agentRoot
            .appendingPathComponent("AgentIntegrations", isDirectory: true)
            .appendingPathComponent("capabilities.json"),
          previousCapabilitiesURL: agentRoot
            .appendingPathComponent("AgentIntegrations", isDirectory: true)
            .appendingPathComponent("capabilities.previous.json")
        )
      self.agentCapabilityStore = capabilityStore
      self.agentCapabilityAuthority =
        agentCapabilityAuthority ?? AgentCapabilityAuthority(store: capabilityStore)
      self.agentEventMonitoringRuntime = agentEventMonitoringRuntime
      self.replaceAgentCapabilitiesOperation =
        replaceAgentCapabilities ?? { replacements, expectedGrantRevisions in
          try await capabilityStore.replaceProfiles(
            replacements,
            expectedGrantRevisions: expectedGrantRevisions
          )
        }
      self.agentProfileProvisionOperation =
        provisionAgentProfile ?? { profileID, credential in
          try await AgentBridgeInstaller.live().provisionAsync(
            profileID: profileID,
            token: credential
          )
        }
      self.prepareAgentInstallConnector = prepareAgentInstallConnector
      self.prepareAgentConnectorOperation = prepareAgentConnector
      self.automaticallyPreparesAgentConnector = automaticallyPreparesAgentConnector
      self.openAgentInstallPrompt = openAgentInstallPrompt
      self.agentProfileDisconnectOperation =
        disconnectAgentProfile ?? { profileID in
          try await AgentBridgeInstaller.live().disconnectAsync(
            profileID: profileID
          )
        }
      self.startupMigrationError = startupMigrationError
      themeSystemObserver = FleckThemeSystemObserver { [weak self] in
        self?.refreshThemeSnapshot()
      }
      applyApplicationAppearance()
      workspace.ensureNoteExists()
      if automaticallyPreparesAgentConnector, startupMigrationError == nil {
        Task { [weak self] in
          await self?.prepareAgentConnector()
        }
      }
      Task { [weak self, notesGlassBackgroundStore] in
        if startupMigrationError == nil {
          let image = await notesGlassBackgroundStore.load()
          self?.notesGlassBackgroundImage = image
        }
        self?.isUpdatingNotesGlassBackground = false
      }
      Task {
        if let startupMigrationError {
          isAgentWorkspaceAvailable = false
          saveError = Self.migrationFailureMessage(for: startupMigrationError)
          await startAgentEventMonitoring()
          finishInitialLoad()
          return
        }
        guard await load() else {
          await startAgentEventMonitoring()
          finishInitialLoad()
          return
        }
        guard await refreshAgentProfiles() else {
          await startAgentEventMonitoring()
          finishInitialLoad()
          return
        }
        do {
          agentCapabilityState = try await self.agentCapabilityStore.loadOrMigrate(
            activeProfileIDs: agentProfiles.map(\.id),
            workspace: workspace
          )
          isAgentWorkspaceAvailable = true
          agentCleanupError = nil
          agentPrivateNoteIDs = agentCapabilityState.privacyPolicy?.deniedNoteIDs ?? []
          agentPrivateFolderIDs = agentCapabilityState.privacyPolicy?.deniedFolderIDs ?? []
        } catch {
          isAgentWorkspaceAvailable = false
          agentCleanupError = Self.agentCapabilityFailureMessage
        }
        refreshAgentActivity()
        await startAgentEventMonitoring()
        finishInitialLoad()
      }
    }

    func refreshThemeSnapshot() {
      let systemAppearance = NSApplication.shared.effectiveAppearance
      let appearance = systemAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        ? FleckThemeAppearance.dark
        : FleckThemeAppearance.light
      let candidate = FleckThemeSnapshot.resolve(
        colorTheme: preferences.colorTheme,
        mode: preferences.theme,
        systemAppearance: appearance,
        reduceTransparency: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency,
        increasedContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast,
        revision: themeSnapshot.revision
      )
      guard candidate != themeSnapshot else { return }
      themeSnapshot = FleckThemeSnapshot.resolve(
        colorTheme: preferences.colorTheme,
        mode: preferences.theme,
        systemAppearance: appearance,
        reduceTransparency: candidate.reduceTransparency,
        increasedContrast: candidate.increasedContrast,
        revision: themeSnapshot.revision &+ 1
      )
    }

    private func applyApplicationAppearance() {
      let application = NSApplication.shared
      switch preferences.theme {
      case .system:
        application.appearance = nil
      case .light:
        application.appearance = NSAppearance(named: .aqua)
      case .dark:
        application.appearance = NSAppearance(named: .darkAqua)
      }
      refreshThemeSnapshot()
    }

    convenience init(
      store: LocalStore? = nil,
      saveOperation: @escaping LegacySaveOperation,
      beforeSaveOperation: BeforeSaveOperation? = nil,
      loadTrashOperation: LoadTrashOperation? = nil
    ) {
      self.init(
        store: store,
        saveOperation: { workspace, preferences, trashedNotes, _ in
          try await saveOperation(workspace, preferences, trashedNotes)
          return .committed
        },
        beforeSaveOperation: beforeSaveOperation,
        loadTrashOperation: loadTrashOperation
      )
    }

    var selectedNote: Note? {
      guard let id = workspace.selectedNoteID else { return nil }
      return workspace.notes.first(where: { $0.id == id })
    }

    func fileReferences(noteID: UUID) -> [NoteFileReference] {
      noteFileReferenceStore?.references(noteID: noteID) ?? []
    }

    func canAddFileReference(noteID: UUID) -> Bool {
      noteFileReferenceStore != nil
        && startupMigrationError == nil
        && workspace.notes.contains(where: { $0.id == noteID })
        && !isLockedNote(noteID)
    }

    func refreshSelectedNoteFileReferences() {
      guard let noteID = workspace.selectedNoteID,
        workspace.notes.contains(where: { $0.id == noteID }),
        let noteFileReferenceStore
      else {
        if !selectedNoteFileReferences.isEmpty { selectedNoteFileReferences = [] }
        return
      }
      let previous = Dictionary(
        uniqueKeysWithValues: selectedNoteFileReferences.map { ($0.id, $0) }
      )
      var didEncounterSaveFailure = false
      let presentations = noteFileReferenceStore.references(noteID: noteID).map {
        reference in
        do {
          let url = try noteFileReferenceStore.resolve(referenceID: reference.id)
          let refreshedReference = noteFileReferenceStore.references(noteID: noteID)
            .first(where: { $0.id == reference.id }) ?? reference
          return NoteFileReferencePresentation(
            reference: refreshedReference,
            url: url,
            isAvailable: true
          )
        } catch NoteFileReferenceStoreError.saveFailed {
          didEncounterSaveFailure = true
          return NoteFileReferencePresentation(
            reference: reference,
            url: previous[reference.id]?.url,
            isAvailable: true
          )
        } catch {
          return NoteFileReferencePresentation(
            reference: reference,
            url: nil,
            isAvailable: false
          )
        }
      }
      if selectedNoteFileReferences != presentations { selectedNoteFileReferences = presentations }
      if didEncounterSaveFailure {
        if noteFileReferenceError != Self.fileReferenceSaveFailureMessage {
          noteFileReferenceError = Self.fileReferenceSaveFailureMessage
        }
      } else if noteFileReferenceError == Self.fileReferenceSaveFailureMessage {
        noteFileReferenceError = nil
      }
    }

    @discardableResult
    func addFileReference(noteID: UUID, url: URL) -> Bool {
      guard canAddFileReference(noteID: noteID), let noteFileReferenceStore else {
        if self.noteFileReferenceStore != nil {
          noteFileReferenceError = "That note is unavailable for file shortcuts."
        }
        return false
      }
      do {
        _ = try noteFileReferenceStore.add(noteID: noteID, url: url)
        noteFileReferenceError = nil
        if workspace.selectedNoteID == noteID {
          refreshSelectedNoteFileReferences()
        }
        return true
      } catch {
        noteFileReferenceError = Self.fileReferenceMessage(for: error)
        return false
      }
    }

    func resolveFileReference(referenceID: UUID) -> URL? {
      guard let noteFileReferenceStore else { return nil }
      do {
        let url = try noteFileReferenceStore.resolve(referenceID: referenceID)
        noteFileReferenceError = nil
        refreshSelectedNoteFileReferences()
        return url
      } catch {
        noteFileReferenceError = Self.fileReferenceMessage(for: error)
        refreshSelectedNoteFileReferences()
        return nil
      }
    }

    func fileReferenceActionFailed(_ message: String) {
      noteFileReferenceError = message
    }

    func inlineNoteImageImportFailed(_ message: String) {
      saveError = message
    }

    func reportUnavailableNoteLink() {
      recordSaveError("Note unavailable", owner: .unavailableNoteLink)
    }

    var saveErrorIsUnavailableNoteLink: Bool {
      saveError != nil && canClearSaveError(ownedBy: .unavailableNoteLink)
    }

    func folderActionFailed(_ message: String, folderID: UUID?) {
      recordSaveError(message, owner: .folder(id: folderID))
    }

    func folderActionSucceeded(folderID: UUID?) {
      let owner = SaveErrorOwner.folder(id: folderID)
      guard saveError != nil, canClearSaveError(ownedBy: owner) else { return }
      recordSaveError(nil, owner: owner)
    }

    func dictationHistoryRetryFailed(_ message: String, captureID: UUID) {
      recordSaveError(message, owner: .dictationHistoryRetry(captureID: captureID))
    }

    func dictationHistoryRetrySucceeded(captureID: UUID) {
      let owner = SaveErrorOwner.dictationHistoryRetry(captureID: captureID)
      guard saveError != nil, canClearSaveError(ownedBy: owner) else { return }
      recordSaveError(nil, owner: owner)
    }

    private func saveErrorDidChange() {
      saveErrorGeneration = UUID()
      if saveError == nil {
        saveFeedback.settle(persistenceFeedbackOutcome)
      }
    }

    private func recordSaveError(_ message: String?, owner: SaveErrorOwner) {
      if message == nil, saveError == nil {
        saveErrorDidChange()
      } else {
        saveError = message
      }
      saveErrorOwner = message == nil ? nil : owner
      saveErrorOwnerGeneration = message == nil ? nil : saveErrorGeneration
    }

    private func canClearSaveError(ownedBy owner: SaveErrorOwner) -> Bool {
      saveError == nil
        || (saveErrorOwner == owner && saveErrorOwnerGeneration == saveErrorGeneration)
    }

    var trashUpdateError: String? {
      canClearSaveError(ownedBy: .trash) ? saveError : nil
    }

    private func recordTrashUpdateError(_ message: String?) {
      guard message != nil || trashUpdateError != nil else { return }
      recordSaveError(message, owner: .trash)
    }

    var canRetryPersistenceSave: Bool {
      saveError != nil && canClearSaveError(ownedBy: .persistence)
    }

    func retryPersistenceSave() {
      guard canRetryPersistenceSave else { return }
      _ = saveNow()
    }

    private var persistenceFeedbackOutcome: SaveFeedbackState {
      if canRetryPersistenceSave { return .failed }
      return presentationPendingGeneration == nil ? .saved : .pending
    }

    @discardableResult
    func relinkFileReference(referenceID: UUID, url: URL) -> Bool {
      guard let noteFileReferenceStore,
        let reference = fileReferencesForAllNotes()
          .first(where: { $0.id == referenceID }),
        canAddFileReference(noteID: reference.noteID)
      else {
        noteFileReferenceError = "That note is unavailable for file shortcuts."
        return false
      }
      do {
        _ = try noteFileReferenceStore.relink(referenceID: referenceID, url: url)
        noteFileReferenceError = nil
        refreshSelectedNoteFileReferences()
        return true
      } catch {
        noteFileReferenceError = Self.fileReferenceMessage(for: error)
        return false
      }
    }

    private func fileReferencesForAllNotes() -> [NoteFileReference] {
      guard let noteFileReferenceStore else { return [] }
      return workspace.notes.flatMap { noteFileReferenceStore.references(noteID: $0.id) }
    }

    @discardableResult
    func removeFileReference(referenceID: UUID, undoManager: UndoManager?) -> Bool {
      guard let reference = selectedNoteFileReferences
        .first(where: { $0.id == referenceID })?.reference
      else { return false }
      return removeFileReference(reference, undoManager: undoManager)
    }

    private func removeFileReference(
      _ reference: NoteFileReference,
      undoManager: UndoManager?
    ) -> Bool {
      guard let noteFileReferenceStore,
        canAddFileReference(noteID: reference.noteID),
        noteFileReferenceStore.references(noteID: reference.noteID)
          .contains(where: { $0.id == reference.id })
      else { return false }
      do {
        let removed = try noteFileReferenceStore.remove(referenceID: reference.id)
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] state in
          state.restoreFileReference(removed, undoManager: undoManager)
        }
        undoManager?.setActionName("Remove File Shortcut")
        noteFileReferenceError = nil
        if workspace.selectedNoteID == reference.noteID {
          refreshSelectedNoteFileReferences()
        }
        return true
      } catch {
        noteFileReferenceError = Self.fileReferenceMessage(for: error)
        return false
      }
    }

    private func restoreFileReference(
      _ reference: NoteFileReference,
      undoManager: UndoManager?
    ) {
      guard let noteFileReferenceStore,
        canAddFileReference(noteID: reference.noteID)
      else { return }
      do {
        try noteFileReferenceStore.restore(reference)
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] state in
          _ = state.removeFileReference(reference, undoManager: undoManager)
        }
        undoManager?.setActionName("Remove File Shortcut")
        noteFileReferenceError = nil
        if workspace.selectedNoteID == reference.noteID {
          refreshSelectedNoteFileReferences()
        }
      } catch {
        noteFileReferenceError = Self.fileReferenceMessage(for: error)
      }
    }

    private static func fileReferenceMessage(for error: Error) -> String {
      switch error as? NoteFileReferenceStoreError {
      case .corruptStore:
        "File shortcuts could not be read. The existing shortcut file was preserved."
      case .invalidFile:
        "Choose a regular file."
      case .duplicateFile, .duplicateReference:
        "That file shortcut is already attached to this note."
      case .bookmarkCreationFailed:
        "Fleck could not remember access to that file."
      case .bookmarkResolutionFailed, .referenceNotFound:
        "That file is unavailable. Locate it or remove the shortcut."
      case .saveFailed:
        fileReferenceSaveFailureMessage
      case nil:
        "File shortcuts could not be updated."
      }
    }

    private static let fileReferenceSaveFailureMessage =
      "File shortcuts could not be saved."

    func visibleNotes(in folderID: UUID?) -> [Note] {
      workspace.notes(inFolderID: folderID)
    }

    func folderScopeForSelectedNote() -> UUID? {
      guard let selectedID = workspace.selectedNoteID else { return nil }
      return folderID(for: selectedID)
    }

    func folderID(for noteID: UUID) -> UUID? {
      guard let folderID = workspace.notes.first(where: { $0.id == noteID })?.folderID,
        workspace.folders.contains(where: { $0.id == folderID })
      else { return nil }
      return folderID
    }

    private func isLockedNoteMembershipChange(
      noteID: UUID,
      targetFolderID: UUID?
    ) -> Bool {
      guard
        !pendingRestoreNoteIDs.contains(noteID),
        !smartCaptureTransferNoteIDs.contains(noteID)
      else { return true }
      guard noteAccessTransactionLocks[noteID] != nil else { return false }
      let currentContext = AgentCapabilityPresentation.noteAccessContext(
        for: noteID,
        in: workspace
      )
      guard currentContext.noteExists else { return true }
      return currentContext.noteFolderID != targetFolderID
    }

    private func isLockedNote(_ noteID: UUID) -> Bool {
      pendingRestoreNoteIDs.contains(noteID)
        || noteAccessTransactionLocks[noteID] != nil
        || smartCaptureTransferNoteIDs.contains(noteID)
    }

    private func isLockedFolder(_ folderID: UUID) -> Bool {
      noteAccessTransactionLocks.values.contains { $0.folderID == folderID }
        || smartCaptureTransferNoteIDs.contains { noteID in
          workspace.notes.first(where: { $0.id == noteID })?.folderID == folderID
        }
        || pendingRestoreNoteIDs.contains { noteID in
          workspace.notes.first(where: { $0.id == noteID })?.folderID == folderID
        }
    }

    private func isLockedContextUnchanged(in workspace: Workspace) -> Bool {
      noteAccessTransactionLocks.values.allSatisfy { lock in
        AgentCapabilityPresentation.noteAccessContext(
          for: lock.capturedContext.noteID,
          in: workspace
        ) == lock.capturedContext
      }
    }

    private func setAgentCapabilityNoteExclusion(
      _ noteID: UUID,
      excluded: Bool
    ) {
      guard
        let manager = agentCapabilityAuthority
          as? any AgentCapabilityExclusionManaging
      else { return }
      if excluded {
        manager.exclude(noteID: noteID)
      } else {
        manager.include(noteID: noteID)
      }
    }

    func refreshAgentEventMonitoring() async {
      guard let agentEventMonitoringRuntime else {
        agentEventSubscriptions = []
        agentEventMonitoringError = nil
        return
      }
      do {
        agentEventSubscriptions = try await agentEventMonitoringRuntime.ownerSummaries(
          workspace: isAgentWorkspaceAvailable ? workspace : nil
        )
        agentEventMonitoringError = nil
      } catch {
        agentEventMonitoringError = Self.agentEventMonitoringRefreshFailureMessage
      }
    }

    func setAgentEventMonitoring(
      subscriptionID: String,
      enabled: Bool,
      allowsAutomaticRenewal: Bool,
      expectedConsentGenerationID: UUID? = nil
    ) async {
      guard let agentEventMonitoringRuntime else {
        agentEventMonitoringError = Self.agentEventMonitoringFailureMessage
        return
      }
      var operationError: String?
      do {
        guard !enabled || expectedConsentGenerationID != nil else {
          throw AgentWorkspaceError(code: .revisionConflict)
        }
        try await agentEventMonitoringRuntime.setOwnerDeliveryConsent(
          subscriptionID: subscriptionID,
          enabled: enabled,
          allowsAutomaticRenewal: enabled && allowsAutomaticRenewal,
          workspaceProvider: enabled ? agentEventWorkspaceProvider() : nil,
          expectedConsentGenerationID: expectedConsentGenerationID
        )
        agentEventMonitoringError = nil
      } catch {
        operationError =
          enabled
          ? "Could not approve or resume this event subscription."
          : "Could not pause this event subscription."
      }
      await refreshAgentEventMonitoring()
      if let operationError {
        agentEventMonitoringError = operationError
      }
    }

    func removeAgentEventMonitoringSubscription(subscriptionID: String) async {
      guard let agentEventMonitoringRuntime else {
        agentEventMonitoringError = Self.agentEventMonitoringFailureMessage
        return
      }
      var operationError: String?
      do {
        try await agentEventMonitoringRuntime.removeSubscription(
          subscriptionID: subscriptionID
        )
        agentEventMonitoringError = nil
      } catch {
        operationError = "Could not remove this event subscription."
      }
      await refreshAgentEventMonitoring()
      if let operationError {
        agentEventMonitoringError = operationError
      }
    }

    func setAgentNotePrivate(noteID: UUID, isPrivate: Bool) async {
      var deniedNoteIDs = agentPrivateNoteIDs
      if isPrivate {
        deniedNoteIDs.insert(noteID)
      } else {
        deniedNoteIDs.remove(noteID)
      }
      await replaceAgentPrivacyPolicy(
        deniedNoteIDs: deniedNoteIDs,
        deniedFolderIDs: agentPrivateFolderIDs
      )
    }

    func setAgentFolderPrivate(folderID: UUID, isPrivate: Bool) async {
      var deniedFolderIDs = agentPrivateFolderIDs
      if isPrivate {
        deniedFolderIDs.insert(folderID)
      } else {
        deniedFolderIDs.remove(folderID)
      }
      await replaceAgentPrivacyPolicy(
        deniedNoteIDs: agentPrivateNoteIDs,
        deniedFolderIDs: deniedFolderIDs
      )
    }

    private func replaceAgentPrivacyPolicy(
      deniedNoteIDs: Set<UUID>,
      deniedFolderIDs: Set<UUID>
    ) async {
      guard !privacyPolicyMutationInProgress else {
        agentEventMonitoringError = "Wait for the current global privacy change to finish."
        return
      }
      let previousPolicy = agentCapabilityState.privacyPolicy
      guard
        previousPolicy?.deniedNoteIDs != deniedNoteIDs
          || previousPolicy?.deniedFolderIDs != deniedFolderIDs
      else {
        return
      }
      privacyPolicyMutationInProgress = true
      defer { privacyPolicyMutationInProgress = false }

      let changedFolderIDs = (previousPolicy?.deniedFolderIDs ?? [])
        .symmetricDifference(deniedFolderIDs)
      let changedNoteIDs = (previousPolicy?.deniedNoteIDs ?? [])
        .symmetricDifference(deniedNoteIDs)
      let affectedNotes = Set(
        workspace.notes.compactMap { note in
          guard let folderID = note.folderID, changedFolderIDs.contains(folderID) else {
            return changedNoteIDs.contains(note.id) ? note.id : nil
          }
          return note.id
        }
      ).union(changedNoteIDs)
      let previouslyDeniedNotes = previousPolicy?.deniedNoteIDs ?? []
      let previouslyDeniedFolders = previousPolicy?.deniedFolderIDs ?? []
      let temporaryExclusions = Set(
        affectedNotes.filter { noteID in
          guard let note = workspace.notes.first(where: { $0.id == noteID }) else {
            return !previouslyDeniedNotes.contains(noteID)
          }
          let folderPreviouslyDenied = note.folderID.map({ previouslyDeniedFolders.contains($0) }) ?? false
          return !previouslyDeniedNotes.contains(noteID)
            && !folderPreviouslyDenied
        }
      )
      for noteID in temporaryExclusions {
        setAgentCapabilityNoteExclusion(noteID, excluded: true)
      }

      var operationError: String?
      do {
        try await pauseEventMonitoringSubscriptions(
          profileIDs: [],
          noteIDs: affectedNotes,
          folderIDs: changedFolderIDs,
          disposition: .permissionChanged
        )
        agentCapabilityState = try await agentCapabilityStore.replacePrivacyPolicy(
          deniedNoteIDs: deniedNoteIDs,
          deniedFolderIDs: deniedFolderIDs,
          expectedGeneration: previousPolicy?.generation
        )
        agentPrivateNoteIDs = deniedNoteIDs
        agentPrivateFolderIDs = deniedFolderIDs
        for noteID in affectedNotes
        where !deniedNoteIDs.contains(noteID)
          && !pendingRestoreNoteIDs.contains(noteID)
          && workspace.notes.first(where: { $0.id == noteID })?.folderID.map({
            !deniedFolderIDs.contains($0)
          }) != false
        {
          setAgentCapabilityNoteExclusion(noteID, excluded: false)
        }
        agentCleanupError = nil
        agentEventMonitoringError = nil
      } catch {
        for noteID in temporaryExclusions
        where !previouslyDeniedNotes.contains(noteID)
          && !pendingRestoreNoteIDs.contains(noteID)
          && workspace.notes.first(where: { $0.id == noteID })?.folderID.map({
            !previouslyDeniedFolders.contains($0)
          }) != false
        {
          setAgentCapabilityNoteExclusion(noteID, excluded: false)
        }
        operationError = "Could not update global Agent privacy."
      }
      await refreshAgentEventMonitoring()
      if let operationError {
        agentEventMonitoringError = operationError
      }
    }

    private func agentEventWorkspaceProvider() -> AgentEventWorkspaceProvider {
      { [weak self] in
        guard let self else {
          throw AgentWorkspaceError(code: .fleckUnavailable)
        }
        try await self.flushPendingPersistenceForAgent()
        return try await MainActor.run {
          guard self.isAgentWorkspaceAvailable, !self.isPersistenceBlocked else {
            throw AgentWorkspaceError(code: .fleckUnavailable)
          }
          return self.workspace
        }
      }
    }

    private func startAgentEventMonitoring() async {
      guard let agentEventMonitoringRuntime else { return }
      await agentEventMonitoringRuntime.start(
        workspaceProvider: agentEventWorkspaceProvider()
      )
      await refreshAgentEventMonitoring()
    }

    private func pauseEventMonitoringSubscriptions(
      profileIDs: Set<UUID>,
      noteIDs: Set<UUID> = [],
      folderIDs: Set<UUID> = [],
      disposition: AgentEventOutboxNonDeliveryDisposition
    ) async throws {
      guard let agentEventMonitoringRuntime else { return }
      try await agentEventMonitoringRuntime.pauseSubscriptions(
        profileIDs: profileIDs,
        noteIDs: noteIDs,
        folderIDs: folderIDs,
        disposition: disposition
      )
    }

    private func acquireNoteAccessTransactionLocks(
      for noteIDs: Set<UUID>,
      ownerID: UUID,
      capturedContexts: [UUID: AgentNoteAccessContext] = [:]
    ) -> Bool {
      guard
        smartCaptureTransferNoteIDs.isDisjoint(with: noteIDs),
        noteIDs.allSatisfy({ noteAccessTransactionLocks[$0] == nil })
      else {
        return false
      }
      for noteID in noteIDs {
        let capturedContext = capturedContexts[noteID]
          ?? AgentCapabilityPresentation.noteAccessContext(
            for: noteID,
            in: workspace
          )
        noteAccessTransactionLocks[noteID] = NoteAccessTransactionLock(
          ownerID: ownerID,
          capturedContext: capturedContext,
          folderID: capturedContext.folderExists
            ? capturedContext.noteFolderID
            : nil
        )
      }
      return true
    }

    private func acquireSmartCaptureTransferLock(
      for noteIDs: Set<UUID>,
      ownerID: UUID
    ) -> Bool {
      guard
        smartCaptureTransferOwnerID == nil,
        awaitedSaveCount == 0,
        transactionOwnedSaveCount == 0,
        pendingRestoreNoteIDs.isEmpty,
        smartCaptureTransferNoteIDs.isDisjoint(with: noteIDs),
        noteIDs.allSatisfy({ noteAccessTransactionLocks[$0] == nil })
      else { return false }
      smartCaptureTransferOwnerID = ownerID
      smartCaptureTransferNoteIDs.formUnion(noteIDs)
      return true
    }

    private func releaseSmartCaptureTransferLock(
      for noteIDs: Set<UUID>,
      ownerID: UUID
    ) {
      guard smartCaptureTransferOwnerID == ownerID else { return }
      smartCaptureTransferOwnerID = nil
      smartCaptureTransferNoteIDs.subtract(noteIDs)
      let waiters = smartCaptureTransferWaiters
      smartCaptureTransferWaiters.removeAll()
      for waiter in waiters {
        waiter.resume()
      }
    }

    private func waitForSmartCaptureTransfer() async {
      while smartCaptureTransferOwnerID != nil {
        await withCheckedContinuation { continuation in
          smartCaptureTransferWaiters.append(continuation)
        }
      }
    }

    private func releaseNoteAccessTransactionLocks(
      for noteIDs: Set<UUID>,
      ownerID: UUID
    ) {
      for noteID in noteIDs {
        guard noteAccessTransactionLocks[noteID]?.ownerID == ownerID else {
          continue
        }
        noteAccessTransactionLocks.removeValue(forKey: noteID)
      }
    }

    private func relevantCapabilityGrants(
      for profile: AgentProfileCapabilities?,
      noteID: UUID
    ) -> [AgentResourceGrant] {
      guard let profile,
        let note = workspace.notes.first(where: { $0.id == noteID })
      else { return [] }
      return profile.grants.filter { grant in
        switch grant.scope {
        case let .note(grantedNoteID):
          return grantedNoteID == noteID
        case let .folderIncludingFutureNotes(folderID):
          return note.folderID == folderID
        }
      }
      .sorted { $0.id.uuidString < $1.id.uuidString }
    }

    private func capabilityMutationAffectsPendingRestoreNote(
      _ replacements: [
        (profile: AgentProfileCapabilities, expectedGrantRevision: UInt64)
      ]
    ) -> Bool {
      replacements.contains { replacement in
        let current = agentCapabilityState.profiles[replacement.profile.profileID]
        return pendingRestoreNoteIDs.contains { noteID in
          let currentGrants = relevantCapabilityGrants(
            for: current,
            noteID: noteID
          )
          let replacementGrants = relevantCapabilityGrants(
            for: replacement.profile,
            noteID: noteID
          )
          if currentGrants != replacementGrants {
            return true
          }
          return current?.allowedCapabilities != replacement.profile.allowedCapabilities
            && (!currentGrants.isEmpty || !replacementGrants.isEmpty)
        }
      }
    }

    private func rejectPendingRestoreCapabilityMutation() {
      agentCleanupError = AgentCapabilityPresentation.conflictMessage
    }

    private func performAgentCapabilitySave(
      operation: @escaping @Sendable () async throws -> AgentCapabilityState,
      failureMessage: String,
      profileIDs: Set<UUID> = []
    ) async -> AgentCapabilitySaveResult {
      do {
        try await pauseEventMonitoringSubscriptions(
          profileIDs: profileIDs,
          disposition: .permissionChanged
        )
        agentCapabilityState = try await operation()
        agentCleanupError = nil
        await refreshAgentEventMonitoring()
        return .succeeded
      } catch let error as AgentWorkspaceError where error.code == .revisionConflict {
        agentCleanupError = AgentCapabilityPresentation.conflictMessage
        return .revisionConflict
      } catch {
        agentCleanupError = failureMessage
        return .failed
      }
    }

    func activeDestinations() -> [DictationRoutingCandidate] {
      let folderNames = Dictionary(uniqueKeysWithValues: workspace.folders.map {
        ($0.id, $0.name)
      })
      return workspace.notes.map {
        DictationRoutingCandidate(
          destination: DictationDestination(noteID: $0.id, title: $0.displayTitle),
          semanticContext: $0.body,
          contentRevision: $0.revision,
          presentationContext: $0.folderID.flatMap { folderNames[$0] } ?? "Unfiled",
          headings: DictationSectionInsertion.headings(
            in: $0,
            defaults: NoteTextAppendDefaults(
              fontFamily: preferences.fontFamily, fontSize: preferences.fontSize
            )
          )
        )
      }
    }

    func capabilityProfile(_ profileID: UUID) -> AgentProfileCapabilities? {
      agentCapabilityState.profiles[profileID]
    }

    static func activeCapabilityProfiles(
      profiles: [AgentIntegrationProfile],
      state: AgentCapabilityState
    ) -> [AgentProfileCapabilities] {
      profiles.compactMap { profile in
        guard !profile.isRevoked else { return nil }
        return state.profiles[profile.id]
      }
    }

    var activeAgentCapabilityProfiles: [AgentProfileCapabilities] {
      Self.activeCapabilityProfiles(profiles: agentProfiles, state: agentCapabilityState)
    }

    func profilesWithReadAccess(to noteID: UUID) -> [AgentIntegrationProfile] {
      agentProfiles.filter { profile in
        guard !profile.isRevoked else { return false }
        guard let capabilities = agentCapabilityState.profiles[profile.id] else {
          return false
        }
        return AgentCapabilityPolicy.authorizationSnapshot(
          for: capabilities,
          workspace: workspace
        ).readableNoteIDs.contains(noteID)
      }
    }

    var sharedNoteIDsWithActiveProfiles: Set<UUID> {
      if let cachedSharedNoteIDs { return cachedSharedNoteIDs }
      let profiles = activeAgentCapabilityProfiles
      guard !profiles.isEmpty else { return [] }
      var shared: Set<UUID> = []
      for profile in profiles {
        shared.formUnion(AgentCapabilityPolicy.authorizationSnapshot(
          for: profile,
          workspace: workspace
        ).readableNoteIDs)
      }
      cachedSharedNoteIDs = shared
      return shared
    }

    func isSharedWithAnyActiveProfile(_ noteID: UUID) -> Bool {
      sharedNoteIDsWithActiveProfiles.contains(noteID)
    }

    @discardableResult
    func updateAgentCapabilitiesForNote(
      noteID: UUID,
      capturedContext: AgentNoteAccessContext,
      replacements: [
        (profile: AgentProfileCapabilities, expectedGrantRevision: UInt64)
      ],
      expectedGrantRevisions: [UUID: UInt64]
    ) async -> AgentNoteAccessSaveResult {
      guard !pendingRestoreNoteIDs.contains(noteID) else {
        return .contextChanged
      }
      guard !capabilityMutationAffectsPendingRestoreNote(replacements) else {
        return .contextChanged
      }
      guard
        capturedContext.noteID == noteID,
        capturedContext.noteExists,
        AgentCapabilityPresentation.noteAccessContextIsUnchanged(
          noteID: noteID,
          captured: capturedContext,
          workspace: workspace
        )
      else {
        return .contextChanged
      }
      let transactionID = UUID()
      guard acquireNoteAccessTransactionLocks(
        for: [noteID],
        ownerID: transactionID,
        capturedContexts: [noteID: capturedContext]
      ) else {
        agentCleanupError = "Could not update Agent access. Try again."
        return .failed
      }
      defer {
        releaseNoteAccessTransactionLocks(
          for: [noteID],
          ownerID: transactionID
        )
      }

      do {
        try await pauseEventMonitoringSubscriptions(
          profileIDs: Set(replacements.map { $0.profile.profileID }),
          noteIDs: [noteID],
          disposition: .permissionChanged
        )
        agentCapabilityState = try await replaceAgentCapabilitiesOperation(
          replacements,
          expectedGrantRevisions
        )
        agentCleanupError = nil
        await refreshAgentEventMonitoring()
        return .succeeded
      } catch let error as AgentWorkspaceError where error.code == .revisionConflict {
        agentCleanupError = AgentCapabilityPresentation.conflictMessage
        return .revisionConflict
      } catch {
        agentCleanupError = "Could not update Agent access. Try again."
        return .failed
      }
    }

    @discardableResult
    func updateAgentCapabilities(
      _ replacement: AgentProfileCapabilities,
      expectedGrantRevision: UInt64
    ) async -> AgentCapabilitySaveResult {
      let replacements = [
        (
          profile: replacement,
          expectedGrantRevision: expectedGrantRevision
        )
      ]
      guard !capabilityMutationAffectsPendingRestoreNote(replacements) else {
        rejectPendingRestoreCapabilityMutation()
        return .revisionConflict
      }
      let expectedGrantRevisions = [
        replacement.profileID: expectedGrantRevision
      ]
      let operation = replaceAgentCapabilitiesOperation
      return await performAgentCapabilitySave(
        operation: {
          try await operation(replacements, expectedGrantRevisions)
        },
        failureMessage: "Could not update Agent capabilities. Try again.",
        profileIDs: [replacement.profileID]
      )
    }

    @discardableResult
    func updateAgentCapabilities(
      _ replacements: [
        (profile: AgentProfileCapabilities, expectedGrantRevision: UInt64)
      ]
    ) async -> AgentCapabilitySaveResult {
      guard !capabilityMutationAffectsPendingRestoreNote(replacements) else {
        rejectPendingRestoreCapabilityMutation()
        return .revisionConflict
      }
      let expectedGrantRevisions = replacements.reduce(
        into: [UUID: UInt64]()
      ) { result, replacement in
        result[replacement.profile.profileID] = replacement.expectedGrantRevision
      }
      let operation = replaceAgentCapabilitiesOperation
      return await performAgentCapabilitySave(
        operation: {
          try await operation(replacements, expectedGrantRevisions)
        },
        failureMessage: "Could not update Agent access. Try again.",
        profileIDs: Set(replacements.map { $0.profile.profileID })
      )
    }

    @discardableResult
    func updateAgentCapabilities(
      _ replacements: [
        (profile: AgentProfileCapabilities, expectedGrantRevision: UInt64)
      ],
      expectedGrantRevisions: [UUID: UInt64]
    ) async -> AgentCapabilitySaveResult {
      guard !capabilityMutationAffectsPendingRestoreNote(replacements) else {
        rejectPendingRestoreCapabilityMutation()
        return .revisionConflict
      }
      let operation = replaceAgentCapabilitiesOperation
      return await performAgentCapabilitySave(
        operation: {
          try await operation(replacements, expectedGrantRevisions)
        },
        failureMessage: "Could not update Agent access. Try again.",
        profileIDs: Set(replacements.map { $0.profile.profileID })
      )
    }

    @discardableResult
    func assignUnassignedLegacyNotes(
      _ noteIDs: Set<UUID>,
      to profileID: UUID,
      expectedGrantRevision: UInt64
    ) async -> AgentCapabilitySaveResult {
      guard pendingRestoreNoteIDs.isDisjoint(with: noteIDs) else {
        rejectPendingRestoreCapabilityMutation()
        return .revisionConflict
      }
      do {
        try await pauseEventMonitoringSubscriptions(
          profileIDs: [profileID],
          noteIDs: noteIDs,
          disposition: .permissionChanged
        )
        agentCapabilityState = try await agentCapabilityStore.assignUnassignedLegacyNotes(
          noteIDs,
          to: profileID,
          expectedGrantRevision: expectedGrantRevision
        )
        agentCleanupError = nil
        await refreshAgentEventMonitoring()
        return .succeeded
      } catch let error as AgentWorkspaceError where error.code == .revisionConflict {
        agentCleanupError = AgentCapabilityPresentation.conflictMessage
        return .revisionConflict
      } catch {
        agentCleanupError = "Could not assign legacy Agent shares. Try again."
        return .failed
      }
    }

    func saveSmartFiling(
      _ plan: DictationFilingPlan,
      captureID: UUID
    ) async throws -> DictationInsertionReceipt {
      try Task.checkCancellation()
      let digest = DictationFilingLedger.digest(plan.text)
      if let receipt = try committedFilingReceipt(text: plan.text, captureID: captureID) {
        return receipt
      }
      let candidates = activeDestinations()
      guard plan.isValid(against: candidates), !plan.outputs.isEmpty else {
        throw DictationFilingSaveError.invalidPlan
      }
      var review: DictationFilingCommit.Review?
      if let reviewID = plan.reviewInboxID, let text = plan.reviewText {
        let currentInboxID = candidates.first {
          $0.destination.title.caseInsensitiveCompare("Inbox") == .orderedSame
        }?.destination.noteID
        let outputs = plan.outputs.filter { $0.destinationID == reviewID }
        guard (plan.newInboxID == nil && currentInboxID == reviewID)
          || (plan.newInboxID == reviewID && currentInboxID == nil
            && !candidates.contains { $0.destination.noteID == reviewID }
            && !trashedNotes.contains { $0.id == reviewID }
            && pendingTrashNotes[reviewID] == nil),
          outputs.count == 1, let output = outputs.first, output.heading == nil,
          output.text.utf8.elementsEqual(text.utf8)
        else { throw DictationFilingSaveError.invalidPlan }
        review = .init(
          textLength: output.insertionText.utf16.count,
          textDigest: DictationFilingLedger.digest(output.insertionText)
        )
      } else if plan.reviewInboxID != nil || plan.reviewText != nil || plan.newInboxID != nil {
        throw DictationFilingSaveError.invalidPlan
      }
      let noteIDs = Set(plan.outputs.map(\.destinationID))
      let ownerID = UUID()
      guard acquireSmartCaptureTransferLock(for: noteIDs, ownerID: ownerID) else {
        throw SmartCaptureTransferBusy()
      }
      defer { releaseSmartCaptureTransferLock(for: noteIDs, ownerID: ownerID) }
      beginAwaitedSave()
      defer { endAwaitedSave() }

      let defaults = NoteTextAppendDefaults(
        fontFamily: preferences.fontFamily, fontSize: preferences.fontSize
      )
      let originals = workspace.notes.filter { noteIDs.contains($0.id) }
      let createdInboxNote = plan.newInboxID.map { Note(id: $0, title: "Inbox") }
      let beforeNotes = originals + (createdInboxNote.map { [$0] } ?? [])
      var attempted = workspace
      let originalSelection = workspace.selectedNoteID
      if let createdInboxNote {
        attempted.notes.append(createdInboxNote)
      }
      let targets = attempted.notes.filter { noteIDs.contains($0.id) }
      guard targets.count == noteIDs.count else { throw DictationFilingSaveError.invalidPlan }
      var insertions: [DictationFilingInsertion] = []
      var learnable: [(noteID: UUID, body: String, ranges: [NSRange], revision: UInt64)] = []
      for original in targets {
        let outputs = plan.outputs.enumerated().filter {
          $0.element.destinationID == original.id
        }.sorted {
          let lhs = $0.element.heading?.insertionUTF16Offset ?? original.body.utf16.count
          let rhs = $1.element.heading?.insertionUTF16Offset ?? original.body.utf16.count
          return lhs == rhs ? $0.offset > $1.offset : lhs > rhs
        }
        var note = original
        var ranges: [(location: Int, length: Int, digest: String)] = []
        for output in outputs {
          let inserted = try DictationSectionInsertion.inserting(
            output.element.insertionText, into: note,
            atUTF16Offset: output.element.heading?.insertionUTF16Offset
              ?? original.body.utf16.count,
            defaults: defaults
          )
          ranges = ranges.map {
            ($0.location >= inserted.location ? $0.location + inserted.length : $0.location,
             $0.length, $0.digest)
          }
          ranges.append((inserted.location, inserted.length, inserted.digest))
          note.body = inserted.body
          note.richTextRTF = inserted.richTextRTF
        }
        attempted.updateContent(id: note.id, body: note.body, rtf: note.richTextRTF)
        guard let updated = attempted.notes.first(where: { $0.id == note.id }) else {
          throw DictationFilingSaveError.invalidPlan
        }
        learnable.append((
          note.id, updated.body,
          ranges.map { NSRange(location: $0.location, length: $0.length) }, updated.revision
        ))
        insertions += ranges.map {
          DictationFilingInsertion(
            noteID: note.id, noteRevision: updated.revision,
            location: $0.location, length: $0.length, digest: $0.digest
          )
        }
      }
      if let reviewID = plan.reviewInboxID {
        guard let index = insertions.firstIndex(where: { $0.noteID == reviewID }) else {
          throw DictationFilingSaveError.invalidPlan
        }
        let insertion = insertions.remove(at: index)
        insertions.insert(insertion, at: 0)
      }
      let committed = DictationFilingCommit(
        captureID: captureID, inputDigest: digest, insertions: insertions, review: review
      )
      let priorLedger = workspace.dictationFilingLedger
      attempted.dictationFilingLedger.commits.append(committed)
      guard attempted.dictationFilingLedger.isValid,
        let receipt = filingReceipt(committed, in: attempted)
      else {
        throw DictationFilingSaveError.invalidPlan
      }
      let afterNotes = attempted.notes.filter { noteIDs.contains($0.id) }
      beginDictationSave()
      defer { endDictationSave() }
      dictationWillInsert(captureID, noteIDs)
      publishDictationWillChange(to: afterNotes, from: workspace, noteIDs: noteIDs)
      writeDictationWorkspace { workspace = attempted }
      do {
        try await saveSmartCaptureTransfer(ownerID: ownerID, requiresCommit: true).value
      } catch {
        publishDictationWillChange(to: originals, from: workspace, noteIDs: noteIDs)
        writeDictationWorkspace {
          rollbackSmartFiling(
            originals: originals, attempted: attempted, ledger: priorLedger,
            createdInboxID: plan.newInboxID, originalSelection: originalSelection
          )
        }
        dictationInsertionFailed(captureID)
        throw error
      }
      for inserted in learnable {
        vocabularyLearning?.dictationInserted(
          captureID: captureID, noteID: inserted.noteID, body: inserted.body,
          ranges: inserted.ranges, revision: inserted.revision
        )
      }
      let undoReceipt = DictationUndoReceipt(
        captureID: captureID, before: beforeNotes, after: afterNotes, filing: committed
      )
      rememberDictationReceipt(undoReceipt)
      dictationDidCommit(undoReceipt)
      return receipt
    }

    private func moveSmartFilingReview(
      _ receipt: DictationInsertionReceipt,
      to destinationID: UUID
    ) async -> DictationInsertionReceipt? {
      guard !Task.isCancelled, smartCaptureTransferOwnerID == nil,
        let committed = receipt.filing, committed.captureID == receipt.captureID,
        committed.state == .committed, let review = committed.review,
        let sourceInsertion = committed.insertions.first, sourceInsertion.noteID == receipt.noteID,
        DictationFilingLedger.digest(receipt.insertedSuffix) == sourceInsertion.digest,
        let ledgerIndex = workspace.dictationFilingLedger.commits.firstIndex(where: {
          $0.captureID == receipt.captureID
        })
      else { return nil }

      let current = workspace.dictationFilingLedger.commits[ledgerIndex]
      if current != committed || !committed.canMoveReview {
        guard current.state == .committed, let insertion = current.insertions.first,
          insertion.noteID == destinationID,
          current == committed || current == committed.movingReview(to: insertion)
        else { return nil }
        return filingReceipt(current, in: workspace)
      }

      guard
        receipt.noteID != destinationID,
        let source = workspace.notes.first(where: { $0.id == receipt.noteID }),
        let destination = workspace.notes.first(where: { $0.id == destinationID }),
        filingReceipt(committed, in: workspace) == receipt,
        sourceInsertion.location + sourceInsertion.length == source.body.utf16.count
      else { return nil }

      let insertions = committed.insertions
      let lockedNoteIDs = Set(insertions.map(\.noteID)).union([destinationID])
      let existingReceipt = recentDictationReceipt(for: receipt.captureID)
      let beforeNotes = mergedDictationBefore(
        existing: existingReceipt, currentBefore: [source, destination]
      )
      let affectedIDs = (existingReceipt?.noteIDs ?? [])
        .union(beforeNotes.map(\.id))
        .union([source.id, destination.id])
      let ownerID = UUID()
      guard acquireSmartCaptureTransferLock(for: lockedNoteIDs, ownerID: ownerID)
      else { return nil }
      defer { releaseSmartCaptureTransferLock(for: lockedNoteIDs, ownerID: ownerID) }
      beginAwaitedSave()
      defer { endAwaitedSave() }

      let notes = workspace.notes.filter { lockedNoteIDs.contains($0.id) }
      guard insertions.allSatisfy({ insertion in
        notes.contains { $0.id == insertion.noteID && $0.revision == insertion.noteRevision }
      }) else { return nil }
      let suffix = receipt.insertedSuffix as NSString
      let text = suffix.substring(from: suffix.length - review.textLength)
      let defaults = NoteTextAppendDefaults(
        fontFamily: preferences.fontFamily, fontSize: preferences.fontSize
      )
      var attempted = workspace
      let priorLedger = workspace.dictationFilingLedger
      do {
        let removed = try DictationSectionInsertion.removing(
          range: NSRange(location: sourceInsertion.location, length: sourceInsertion.length),
          digest: sourceInsertion.digest, from: source, defaults: defaults
        )
        let appended = try DictationSectionInsertion.inserting(
          text, into: destination, atUTF16Offset: destination.body.utf16.count, defaults: defaults
        )
        attempted.updateContent(id: source.id, body: removed.body, rtf: removed.richTextRTF)
        attempted.updateContent(id: destination.id, body: appended.body, rtf: appended.richTextRTF)
        guard let updated = attempted.notes.first(where: { $0.id == destination.id }),
          let moved = committed.movingReview(to: .init(
            noteID: destination.id, noteRevision: updated.revision,
            location: appended.location, length: appended.length, digest: appended.digest
          )),
          let movedReceipt = filingReceipt(moved, in: attempted)
        else { return nil }
        attempted.dictationFilingLedger.commits[ledgerIndex] = moved
        guard attempted.dictationFilingLedger.preserves(priorLedger) else { return nil }
        let afterNotes = attempted.notes.filter { affectedIDs.contains($0.id) }
        beginDictationSave()
        defer { endDictationSave() }
        publishDictationWillChange(to: afterNotes, from: workspace, noteIDs: affectedIDs)
        writeDictationWorkspace { workspace = attempted }
        do {
          try await saveSmartCaptureTransfer(ownerID: ownerID, requiresCommit: true).value
        } catch {
          publishDictationWillChange(
            to: [source, destination], from: workspace, noteIDs: affectedIDs
          )
          writeDictationWorkspace {
            rollbackSmartFiling(
              originals: [source, destination], attempted: attempted, ledger: priorLedger
            )
          }
          return nil
        }
        let undoReceipt = DictationUndoReceipt(
          captureID: receipt.captureID, before: beforeNotes, after: afterNotes, filing: moved
        )
        rememberDictationReceipt(undoReceipt)
        dictationDidCommit(undoReceipt)
        return movedReceipt
      } catch { return nil }
    }

    private func undoSmartFiling(_ receipt: DictationInsertionReceipt) async -> Bool {
      guard let committed = receipt.filing, committed.captureID == receipt.captureID,
        committed.state == .committed,
        committed.insertions.first?.noteID == receipt.noteID,
        let ledgerIndex = workspace.dictationFilingLedger.commits.firstIndex(of: committed),
        committed.review == nil || filingReceipt(committed, in: workspace) == receipt
      else { return false }
      let noteIDs = Set(committed.insertions.map(\.noteID))
      let ownerID = UUID()
      guard acquireSmartCaptureTransferLock(for: noteIDs, ownerID: ownerID) else {
        return false
      }
      defer { releaseSmartCaptureTransferLock(for: noteIDs, ownerID: ownerID) }
      beginAwaitedSave()
      defer { endAwaitedSave() }
      let defaults = NoteTextAppendDefaults(
        fontFamily: preferences.fontFamily, fontSize: preferences.fontSize
      )
      let originals = workspace.notes.filter { noteIDs.contains($0.id) }
      guard originals.count == noteIDs.count else { return false }
      var attempted = workspace
      do {
        for original in originals {
          let insertions = committed.insertions.filter { $0.noteID == original.id }
            .sorted { $0.location > $1.location }
          guard insertions.allSatisfy({ $0.noteRevision == original.revision }) else {
            return false
          }
          var note = original
          for insertion in insertions {
            let removed = try DictationSectionInsertion.removing(
              range: NSRange(location: insertion.location, length: insertion.length),
              digest: insertion.digest, from: note, defaults: defaults
            )
            note.body = removed.body
            note.richTextRTF = removed.richTextRTF
          }
          attempted.updateContent(id: note.id, body: note.body, rtf: note.richTextRTF)
        }
      } catch { return false }
      let priorLedger = workspace.dictationFilingLedger
      attempted.dictationFilingLedger.commits[ledgerIndex].state = .undone
      let afterNotes = attempted.notes.filter { noteIDs.contains($0.id) }
      beginDictationSave()
      defer { endDictationSave() }
      publishDictationWillChange(to: afterNotes, from: workspace, noteIDs: noteIDs)
      writeDictationWorkspace { workspace = attempted }
      do {
        try await saveSmartCaptureTransfer(ownerID: ownerID, requiresCommit: true).value
        forgetDictationReceipt(receipt.captureID)
        return true
      } catch {
        publishDictationWillChange(to: originals, from: workspace, noteIDs: noteIDs)
        writeDictationWorkspace {
          rollbackSmartFiling(originals: originals, attempted: attempted, ledger: priorLedger)
        }
        return false
      }
    }

    private func rollbackSmartFiling(
      originals: [Note], attempted: Workspace, ledger: DictationFilingLedger,
      createdInboxID: UUID? = nil, originalSelection: UUID? = nil
    ) {
      for original in originals {
        if let index = workspace.notes.firstIndex(where: { $0.id == original.id }),
          workspace.notes[index] == attempted.notes.first(where: { $0.id == original.id })
        {
          workspace.notes[index] = original
        }
      }
      if let createdInboxID,
        let index = workspace.notes.firstIndex(where: { $0.id == createdInboxID }),
        workspace.notes[index] == attempted.notes.first(where: { $0.id == createdInboxID })
      {
        workspace.notes.remove(at: index)
        if workspace.selectedNoteID == createdInboxID {
          workspace.selectedNoteID = originalSelection
          workspace.ensureNoteExists()
        }
      }
      if workspace.dictationFilingLedger == attempted.dictationFilingLedger {
        workspace.dictationFilingLedger = ledger
      }
    }

    private func committedFilingReceipt(
      text: String, captureID: UUID
    ) throws -> DictationInsertionReceipt? {
      guard let committed = workspace.dictationFilingLedger.commits.first(where: {
        $0.captureID == captureID
      }) else { return nil }
      guard smartCaptureTransferOwnerID == nil else { throw SmartCaptureTransferBusy() }
      guard committed.state == .committed,
        committed.inputDigest == DictationFilingLedger.digest(text),
        let receipt = filingReceipt(committed, in: workspace)
      else { throw DictationFilingSaveError.conflictingCapture }
      return receipt
    }

    private func filingReceipt(
      _ committed: DictationFilingCommit, in workspace: Workspace
    ) -> DictationInsertionReceipt? {
      guard let first = committed.insertions.first else { return nil }
      var suffix = ""
      if let review = committed.review {
        guard let note = workspace.notes.first(where: { $0.id == first.noteID }),
          first.location >= 0, review.textLength > 0, first.length >= review.textLength,
          first.location <= note.body.utf16.count,
          first.length <= note.body.utf16.count - first.location
        else { return nil }
        suffix = (note.body as NSString).substring(
          with: NSRange(location: first.location, length: first.length)
        )
        let separatorLength = first.length - review.textLength
        guard separatorLength <= 2,
          (suffix as NSString).substring(to: separatorLength).allSatisfy({ $0 == "\n" }),
          DictationFilingLedger.digest(suffix) == first.digest,
          DictationFilingLedger.digest((suffix as NSString).substring(from: separatorLength))
            == review.textDigest
        else { return nil }
      }
      return DictationInsertionReceipt(
        captureID: committed.captureID, noteID: first.noteID, insertedSuffix: suffix, filing: committed
      )
    }

    func saveSmartCapture(
      text: String,
      captureID: UUID,
      destinationID: UUID?
    ) async throws -> DictationInsertionReceipt {
      try await saveSmartCapture(
        text: text, captureID: captureID, destinationID: destinationID, deferred: false
      )
    }

    func saveDeferredSmartCapture(
      text: String,
      captureID: UUID,
      destinationID: UUID?
    ) async throws -> DictationInsertionReceipt {
      try await saveSmartCapture(
        text: text, captureID: captureID, destinationID: destinationID, deferred: true
      )
    }

    private func saveSmartCapture(
      text: String,
      captureID: UUID,
      destinationID: UUID?,
      deferred: Bool
    ) async throws -> DictationInsertionReceipt {
      if let receipt = try committedFilingReceipt(text: text, captureID: captureID) {
        return receipt
      }
      let destinationIndex: Int
      let originalNote: Note
      let createdInbox: Bool
      if let destinationID,
        let index = workspace.notes.firstIndex(where: { $0.id == destinationID })
      {
        destinationIndex = index
        originalNote = workspace.notes[index]
        createdInbox = false
      } else if let index = workspace.notes.firstIndex(where: {
        $0.title.caseInsensitiveCompare("Inbox") == .orderedSame
      }) {
        destinationIndex = index
        originalNote = workspace.notes[index]
        createdInbox = false
      } else {
        let inbox = Note(title: "Inbox")
        destinationIndex = workspace.notes.endIndex
        originalNote = inbox
        createdInbox = true
      }

      let noteID = originalNote.id
      guard !smartCaptureTransferNoteIDs.contains(noteID) else {
        throw SmartCaptureTransferBusy()
      }
      let ownerID = UUID()
      if deferred, !acquireSmartCaptureTransferLock(for: [noteID], ownerID: ownerID) {
        throw SmartCaptureTransferBusy()
      }
      defer {
        if deferred { releaseSmartCaptureTransferLock(for: [noteID], ownerID: ownerID) }
      }
      beginAwaitedSave()
      defer { endAwaitedSave() }
      let appended = NoteTextAppender.appending(
        text,
        to: originalNote,
        defaults: NoteTextAppendDefaults(
          fontFamily: preferences.fontFamily,
          fontSize: preferences.fontSize
        )
      )
      let priorLedger = workspace.dictationFilingLedger
      if deferred, appended.insertedSuffix.isEmpty {
        throw DictationFilingSaveError.invalidPlan
      }
      beginDictationSave()
      defer { endDictationSave() }
      dictationWillInsert(captureID, [noteID])
      if createdInbox
        || !originalNote.body.utf8.elementsEqual(appended.body.utf8)
        || originalNote.richTextRTF != appended.richTextRTF
      {
        dictationWillChange(noteID, appended.body)
      }
      writeDictationWorkspace {
        if createdInbox { workspace.notes.append(originalNote) }
        workspace.updateContent(
          id: noteID,
          body: appended.body,
          rtf: appended.richTextRTF
        )
      }
      let insertedNote = workspace.notes[destinationIndex]
      var committedFiling: DictationFilingCommit?
      do {
        if deferred {
          let suffix = appended.insertedSuffix
          let commit = DictationFilingCommit(
            captureID: captureID,
            inputDigest: DictationFilingLedger.digest(text),
            insertions: [.init(
              noteID: noteID,
              noteRevision: insertedNote.revision,
              location: insertedNote.body.utf16.count - suffix.utf16.count,
              length: suffix.utf16.count,
              digest: DictationFilingLedger.digest(suffix)
            )]
          )
          writeDictationWorkspace {
            workspace.dictationFilingLedger.commits.append(commit)
          }
          committedFiling = commit
          try await saveSmartCaptureTransfer(ownerID: ownerID, requiresCommit: true).value
        } else {
          try await saveNow(transactionOwned: true).value
        }
      } catch {
        publishDictationWillChange(
          to: createdInbox ? [] : [originalNote], from: workspace, noteIDs: [noteID]
        )
        writeDictationWorkspace {
          if deferred { workspace.dictationFilingLedger = priorLedger }
          rollbackSmartCapture(
            noteID: noteID,
            insertedNote: insertedNote,
            originalNote: originalNote,
            createdInbox: createdInbox
          )
        }
        dictationInsertionFailed(captureID)
        throw error
      }
      let receipt = DictationInsertionReceipt(
        captureID: captureID,
        noteID: noteID,
        insertedSuffix: appended.insertedSuffix
      )
      if workspace.notes.first(where: { $0.id == noteID }) == insertedNote {
        let length = appended.insertedSuffix.utf16.count
        vocabularyLearning?.dictationInserted(
          captureID: captureID, noteID: noteID, body: insertedNote.body,
          ranges: [NSRange(location: insertedNote.body.utf16.count - length, length: length)],
          revision: insertedNote.revision
        )
        committedSmartCaptures[noteID] = CommittedSmartCapture(
          receipt: receipt,
          noteRevision: insertedNote.revision,
          folderID: insertedNote.folderID
        )
      }
      let undoReceipt = DictationUndoReceipt(
        captureID: captureID,
        before: [originalNote],
        after: [insertedNote],
        filing: committedFiling
      )
      rememberDictationReceipt(undoReceipt)
      dictationDidCommit(undoReceipt)
      return receipt
    }

    func moveSmartCapture(
      _ receipt: DictationInsertionReceipt,
      to destinationID: UUID
    ) async -> DictationInsertionReceipt? {
      if receipt.filing != nil {
        return await moveSmartFilingReview(receipt, to: destinationID)
      }
      guard
        !Task.isCancelled,
        !receipt.insertedSuffix.isEmpty,
        receipt.noteID != destinationID,
        let sourceIndex = workspace.notes.firstIndex(where: { $0.id == receipt.noteID }),
        let destinationIndex = workspace.notes.firstIndex(where: { $0.id == destinationID })
      else { return nil }

      let source = workspace.notes[sourceIndex]
      let destination = workspace.notes[destinationIndex]
      guard
        let committedCapture = committedSmartCaptures[receipt.noteID],
        committedCapture.receipt == receipt,
        committedCapture.noteRevision == source.revision,
        source.body.hasSuffix(receipt.insertedSuffix),
        let sourceRTF = removingSuffix(receipt.insertedSuffix, from: source.richTextRTF)
      else { return nil }

      let priorSourceBody = String(source.body.dropLast(receipt.insertedSuffix.count))
      let capturedText: String
      if priorSourceBody.isEmpty {
        capturedText = receipt.insertedSuffix
      } else {
        guard receipt.insertedSuffix.hasPrefix("\n\n") else { return nil }
        capturedText = String(receipt.insertedSuffix.dropFirst(2))
      }
      let appended = NoteTextAppender.appending(
        capturedText,
        to: destination,
        defaults: NoteTextAppendDefaults(
          fontFamily: preferences.fontFamily,
          fontSize: preferences.fontSize
        )
      )
      let lockedNoteIDs: Set<UUID> = [source.id, destination.id]
      let transferOwnerID = UUID()
      guard acquireSmartCaptureTransferLock(
        for: lockedNoteIDs,
        ownerID: transferOwnerID
      ) else { return nil }
      defer {
        releaseSmartCaptureTransferLock(
          for: lockedNoteIDs,
          ownerID: transferOwnerID
        )
      }
      let previousDestinationCapture = committedSmartCaptures[destinationID]
      let existingReceipt = recentDictationReceipt(for: receipt.captureID)
      let beforeNotes = mergedDictationBefore(
        existing: existingReceipt, currentBefore: [source, destination]
      )

      beginAwaitedSave()
      defer { endAwaitedSave() }
      beginDictationSave()
      defer { endDictationSave() }
      if !source.body.utf8.elementsEqual(priorSourceBody.utf8)
        || source.richTextRTF != sourceRTF
      {
        dictationWillChange(source.id, priorSourceBody)
      }
      if !destination.body.utf8.elementsEqual(appended.body.utf8)
        || destination.richTextRTF != appended.richTextRTF
      {
        dictationWillChange(destination.id, appended.body)
      }
      writeDictationWorkspace {
        workspace.updateContent(id: source.id, body: priorSourceBody, rtf: sourceRTF)
        workspace.updateContent(
          id: destination.id,
          body: appended.body,
          rtf: appended.richTextRTF
        )
      }
      guard
        let attemptedSource = workspace.notes.first(where: { $0.id == source.id }),
        let attemptedDestination = workspace.notes.first(where: { $0.id == destination.id })
      else { return nil }

      let movedReceipt = DictationInsertionReceipt(
        captureID: receipt.captureID,
        noteID: destination.id,
        insertedSuffix: appended.insertedSuffix
      )
      let saveTask = saveSmartCaptureTransfer(ownerID: transferOwnerID)
      do {
        try await withTaskCancellationHandler {
          try await saveTask.value
        } onCancel: {
          saveTask.cancel()
        }
      } catch {
        publishDictationWillChange(
          to: [source, destination], from: workspace,
          noteIDs: [source.id, destination.id]
        )
        writeDictationWorkspace {
          rollbackSmartCaptureMove(
            source: source,
            attemptedSource: attemptedSource,
            destination: destination,
            attemptedDestination: attemptedDestination
          )
        }
        return nil
      }

      if committedSmartCaptures[source.id] == committedCapture {
        committedSmartCaptures.removeValue(forKey: source.id)
      }
      if workspace.notes.first(where: { $0.id == destination.id }) == attemptedDestination,
        committedSmartCaptures[destination.id] == previousDestinationCapture
      {
        committedSmartCaptures[destination.id] = CommittedSmartCapture(
          receipt: movedReceipt,
          noteRevision: attemptedDestination.revision,
          folderID: attemptedDestination.folderID
        )
      }
      let afterNotes = mergedDictationAfter(
        existing: existingReceipt, updated: [attemptedSource, attemptedDestination]
      )
      let undoReceipt = DictationUndoReceipt(
        captureID: receipt.captureID,
        before: beforeNotes,
        after: afterNotes,
        filing: existingReceipt?.filing
      )
      rememberDictationReceipt(undoReceipt)
      dictationDidCommit(undoReceipt)
      return movedReceipt
    }

    /// Swaps the words of a dictation still untouched since it was saved. Refuses once anyone has edited or
    /// moved the note, or has the cursor in those words.
    func replaceSmartCapture(
      _ receipt: DictationInsertionReceipt,
      replacing oldText: String,
      with newText: String
    ) async -> DictationInsertionReceipt? {
      guard
        receipt.filing == nil,
        !Task.isCancelled,
        let index = workspace.notes.firstIndex(where: { $0.id == receipt.noteID }),
        !smartCaptureTransferNoteIDs.contains(receipt.noteID)
      else { return nil }
      let note = workspace.notes[index]
      guard
        let committedCapture = committedSmartCaptures[receipt.noteID],
        committedCapture.receipt == receipt,
        committedCapture.noteRevision == note.revision,
        committedCapture.folderID == note.folderID,
        !isDictationInUse(note.id, NSRange(
          location: max(0, note.body.utf16.count - oldText.utf16.count), length: oldText.utf16.count
        )),
        let replaced = NoteTextAppender.replacingTail(
          oldText,
          of: receipt.insertedSuffix,
          with: newText,
          in: note,
          defaults: NoteTextAppendDefaults(
            fontFamily: preferences.fontFamily,
            fontSize: preferences.fontSize
          )
        )
      else { return nil }

      guard let existingReceipt = recentDictationReceipt(for: receipt.captureID) else { return nil }
      beginAwaitedSave()
      defer { endAwaitedSave() }
      beginDictationSave()
      defer { endDictationSave() }
      if !note.body.utf8.elementsEqual(replaced.body.utf8)
        || note.richTextRTF != replaced.richTextRTF
      {
        dictationWillChange(receipt.noteID, replaced.body)
      }
      willRewordDictation(receipt.noteID)
      writeDictationWorkspace {
        workspace.updateContent(id: receipt.noteID, body: replaced.body, rtf: replaced.richTextRTF)
      }
      let attemptedNote = workspace.notes[index]
      do {
        try await saveNow(transactionOwned: true).value
      } catch {
        publishDictationWillChange(
          to: [note], from: workspace, noteIDs: [receipt.noteID]
        )
        writeDictationWorkspace {
          if let currentIndex = workspace.notes.firstIndex(where: { $0.id == receipt.noteID }),
            workspace.notes[currentIndex] == attemptedNote
          {
            workspace.notes[currentIndex] = note
          }
        }
        return nil
      }
      let replacedReceipt = DictationInsertionReceipt(
        captureID: receipt.captureID,
        noteID: receipt.noteID,
        insertedSuffix: replaced.insertedSuffix
      )
      if committedSmartCaptures[receipt.noteID] == committedCapture {
        committedSmartCaptures.removeValue(forKey: receipt.noteID)
      }
      if workspace.notes.first(where: { $0.id == receipt.noteID }) == attemptedNote {
        committedSmartCaptures[receipt.noteID] = CommittedSmartCapture(
          receipt: replacedReceipt,
          noteRevision: attemptedNote.revision,
          folderID: attemptedNote.folderID
        )
        let length = replaced.insertedSuffix.utf16.count
        vocabularyLearning?.dictationInserted(
          captureID: receipt.captureID, noteID: receipt.noteID, body: attemptedNote.body,
          ranges: [NSRange(location: attemptedNote.body.utf16.count - length, length: length)],
          revision: attemptedNote.revision
        )
      }
      let afterNotes = mergedDictationAfter(existing: existingReceipt, updated: [attemptedNote])
      let undoReceipt = DictationUndoReceipt(
        captureID: receipt.captureID,
        before: existingReceipt.before,
        after: afterNotes,
        filing: existingReceipt.filing,
        cleanedSuffix: existingReceipt.filing == nil ? nil : replaced.insertedSuffix
      )
      rememberDictationReceipt(undoReceipt)
      dictationDidCommit(undoReceipt)
      return replacedReceipt
    }

    func undoSmartCapture(_ receipt: DictationInsertionReceipt) async -> Bool {
      if receipt.filing != nil { return await undoSmartFiling(receipt) }
      guard let index = workspace.notes.firstIndex(where: { $0.id == receipt.noteID }) else {
        return false
      }
      guard !smartCaptureTransferNoteIDs.contains(receipt.noteID) else { return false }
      beginAwaitedSave()
      defer { endAwaitedSave() }
      workspace.selectedNoteID = receipt.noteID
      let note = workspace.notes[index]
      guard
        let committedCapture = committedSmartCaptures[receipt.noteID],
        committedCapture.receipt == receipt,
        committedCapture.noteRevision == note.revision,
        !receipt.insertedSuffix.isEmpty,
        note.body.hasSuffix(receipt.insertedSuffix),
        let richTextRTF = removingSuffix(receipt.insertedSuffix, from: note.richTextRTF)
      else {
        return false
      }

      let targetBody = String(note.body.dropLast(receipt.insertedSuffix.count))
      beginDictationSave()
      defer { endDictationSave() }
      if !note.body.utf8.elementsEqual(targetBody.utf8)
        || note.richTextRTF != richTextRTF
      {
        dictationWillChange(receipt.noteID, targetBody)
      }
      writeDictationWorkspace {
        workspace.updateContent(
          id: receipt.noteID,
          body: targetBody,
          rtf: richTextRTF
        )
      }
      let attemptedUndoNote = workspace.notes[index]
      do {
        try await saveNow(transactionOwned: true).value
        if committedSmartCaptures[receipt.noteID] == committedCapture {
          committedSmartCaptures.removeValue(forKey: receipt.noteID)
        }
        forgetDictationReceipt(receipt.captureID)
        return true
      } catch {
        publishDictationWillChange(
          to: [note], from: workspace, noteIDs: [receipt.noteID]
        )
        writeDictationWorkspace {
          if let currentIndex = workspace.notes.firstIndex(where: { $0.id == receipt.noteID }) {
            if workspace.notes[currentIndex] == attemptedUndoNote {
              workspace.notes[currentIndex] = note
            }
            workspace.selectedNoteID = receipt.noteID
          }
        }
        return false
      }
    }

    func reverseDictation(
      _ receipt: DictationUndoReceipt, redoID: UUID?
    ) async -> DictationUndoReceipt? {
      let undo = redoID == nil
      guard !Task.isCancelled, !receipt.noteIDs.isEmpty,
        receipt.matches(workspace, undo: undo)
      else { return nil }
      if !undo, let redoID, redoID == receipt.captureID { return nil }
      let ownerID = UUID()
      guard acquireSmartCaptureTransferLock(for: receipt.noteIDs, ownerID: ownerID) else {
        return nil
      }
      defer { releaseSmartCaptureTransferLock(for: receipt.noteIDs, ownerID: ownerID) }
      beginAwaitedSave()
      defer { endAwaitedSave() }

      let originalNotes = workspace.notes.filter { receipt.noteIDs.contains($0.id) }
      let target = undo ? receipt.before : receipt.after
      let priorLedger = workspace.dictationFilingLedger
      var attempted = applyingDictationSnapshots(target, to: workspace)
      var newFiling: DictationFilingCommit?
      if let filing = receipt.filing {
        if undo {
          guard let index = attempted.dictationFilingLedger.commits.firstIndex(where: {
            $0.captureID == filing.captureID
          }),
            attempted.dictationFilingLedger.commits[index] == filing,
            attempted.dictationFilingLedger.commits[index].state == .committed
          else { return nil }
          attempted.dictationFilingLedger.commits[index].state = .undone
          guard attempted.dictationFilingLedger.isValid,
            attempted.dictationFilingLedger.preserves(priorLedger)
          else { return nil }
        } else {
          guard let redoID,
            let existingIndex = attempted.dictationFilingLedger.commits.firstIndex(where: {
              $0.captureID == filing.captureID
            }),
            attempted.dictationFilingLedger.commits[existingIndex].state == .undone,
            attempted.dictationFilingLedger.commits[existingIndex].inputDigest == filing.inputDigest,
            attempted.dictationFilingLedger.commits[existingIndex].insertions == filing.insertions,
            attempted.dictationFilingLedger.commits[existingIndex].review == filing.review,
            !attempted.dictationFilingLedger.commits.contains(where: { $0.captureID == redoID }),
            let redone = redoneFilingCommit(
              filing, captureID: redoID, cleanedSuffix: receipt.cleanedSuffix, in: attempted
            )
          else { return nil }
          attempted.dictationFilingLedger.commits.append(redone)
          guard attempted.dictationFilingLedger.isValid,
            attempted.dictationFilingLedger.preserves(priorLedger)
          else { return nil }
          newFiling = redone
        }
      }
      let targetNotes = attempted.notes.filter { receipt.noteIDs.contains($0.id) }
      beginDictationSave()
      defer { endDictationSave() }
      publishDictationWillChange(to: targetNotes, from: workspace, noteIDs: receipt.noteIDs)
      writeDictationWorkspace { workspace = attempted }
      do {
        try await saveSmartCaptureTransfer(ownerID: ownerID, requiresCommit: true).value
      } catch {
        publishDictationWillChange(
          to: originalNotes, from: workspace, noteIDs: receipt.noteIDs
        )
        writeDictationWorkspace {
          rollbackSmartFiling(originals: originalNotes, attempted: attempted, ledger: priorLedger)
        }
        return nil
      }
      for noteID in receipt.noteIDs {
        committedSmartCaptures.removeValue(forKey: noteID)
      }
      if undo {
        forgetDictationReceipt(receipt.captureID)
        return receipt
      }
      guard let redoID else { return nil }
      let redoneReceipt = DictationUndoReceipt(
        captureID: redoID,
        before: receipt.before,
        after: receipt.after,
        filing: newFiling
      )
      forgetDictationReceipt(receipt.captureID)
      rememberDictationReceipt(redoneReceipt)
      return redoneReceipt
    }

    func flushFocusedDictationSave(
      captureID: UUID
    ) async throws -> FocusedDictationPersistenceReceipt {
      beginAwaitedSave()
      defer { endAwaitedSave() }
      try await saveNow(transactionOwned: true).value
      return FocusedDictationPersistenceReceipt(captureID: captureID)
    }

    func flushFocusedDictationSave() async throws {
      _ = try await flushFocusedDictationSave(captureID: UUID())
    }

    func compensateFocusedDictationSave(
      _ receipt: FocusedDictationPersistenceReceipt
    ) async -> Bool {
      beginAwaitedSave()
      defer { endAwaitedSave() }
      do {
        try await saveNow(transactionOwned: true).value
        return true
      } catch {
        return false
      }
    }

    func select(_ id: UUID, countsAsOpen: Bool = false) {
      let signpostState = FleckPerformanceSignposts.signposter.beginInterval(
        FleckPerformanceSignposts.noteSwitchState
      )
      defer {
        FleckPerformanceSignposts.signposter.endInterval(
          FleckPerformanceSignposts.noteSwitchState,
          signpostState
        )
      }

      updateNoteSelection(id, countsAsOpen: countsAsOpen)
    }

    @discardableResult
    func revealHistoryNote(_ id: UUID) -> Bool {
      guard workspace.notes.contains(where: { $0.id == id }) else { return false }
      select(id)
      historyNoteRevealCount += 1
      return true
    }

    private func updateNoteSelection(_ id: UUID, countsAsOpen: Bool) {
      let analytics = countsAsOpen ? (usageAnalytics ?? UsageAnalytics.shared) : nil
      let selectionChanged = id != workspace.selectedNoteID
      let opened = analytics?.isEnabled == true && selectionChanged
        && workspace.notes.contains { $0.id == id }
      if selectionChanged {
        workspace.selectedNoteID = id
      }
      scheduleSave()
      if opened { analytics?.record(.noteOpened) }
    }

    func addNote() {
      _ = addNote(inFolderID: nil)
    }

    @discardableResult
    func addNote(inFolderID targetFolderID: UUID?) -> UUID {
      let folderID = validFolderIDOrUnfiled(targetFolderID)
      let note = Note(folderID: folderID)
      workspace.addNote(note)
      scheduleSave()
      UsageAnalytics.shared.record(.noteCreated)
      return note.id
    }

    func importNote(_ note: Note) {
      importNote(note, intoFolderID: nil)
    }

    func importNote(_ note: Note, intoFolderID targetFolderID: UUID?) {
      var imported = note
      guard
        !isLockedNote(imported.id)
          || workspace.notes.contains(where: { $0.id == imported.id })
      else { return }
      if workspace.notes.contains(where: { $0.id == imported.id }) {
        imported = Note(
          id: UUID(),
          title: imported.title,
          body: imported.body,
          richTextRTF: imported.richTextRTF,
          tabColorHex: imported.tabColorHex,
          createdAt: imported.createdAt,
          modifiedAt: imported.modifiedAt,
          isPinned: imported.isPinned,
          agentAccess: imported.agentAccess,
          revision: imported.revision,
          folderID: imported.folderID,
          titleFontFamily: imported.titleFontFamily
        )
      }
      imported.folderID = validFolderIDOrUnfiled(targetFolderID)
      workspace.addNote(imported)
      scheduleSave()
    }

    @discardableResult
    func createFolder(named name: String) throws -> Folder {
      var updated = workspace
      let folder = try updated.createFolder(name: name)
      workspace = updated
      scheduleSave()
      return folder
    }

    func renameFolder(id: UUID, name: String) throws {
      var updated = workspace
      try updated.renameFolder(id: id, name: name)
      guard updated != workspace else { return }
      workspace = updated
      scheduleSave()
    }

    func reorderFolder(id: UUID, to postRemovalIndex: Int) throws {
      var updated = workspace
      try updated.reorderFolder(id: id, to: postRemovalIndex)
      guard updated != workspace else { return }
      workspace = updated
      scheduleSave()
    }

    func deleteFolder(id: UUID, activeFolderID: UUID? = nil) throws {
      guard !isLockedFolder(id) else { return }
      let selectedID = workspace.selectedNoteID
      let selectedWasMember = workspace.notes.contains {
        $0.id == selectedID && $0.folderID == id
      }
      var updated = workspace
      try updated.deleteFolder(id: id)

      guard activeFolderID == id else {
        guard updated != workspace else { return }
        workspace = updated
        scheduleSave()
        return
      }

      if selectedWasMember, let selectedID {
        updated.selectedNoteID = selectedID
      } else if let firstUnfiled = updated.notes(inFolderID: nil).first {
        updated.selectedNoteID = firstUnfiled.id
      } else if let selectedID,
        updated.notes.contains(where: { $0.id == selectedID })
      {
        updated.selectedNoteID = selectedID
      } else {
        updated.ensureNoteExists()
      }

      guard updated != workspace else { return }
      workspace = updated
      scheduleSave()
    }

    @discardableResult
    func moveNote(
      _ id: UUID,
      fromFolderID sourceFolderID: UUID?,
      toFolderID targetFolderID: UUID?,
      activeFolderID: UUID? = nil
    ) -> Bool {
      guard let note = workspace.notes.first(where: { $0.id == id }),
        note.folderID == sourceFolderID
      else { return false }
      return moveNote(
        id,
        toFolderID: targetFolderID,
        activeFolderID: activeFolderID
      )
    }

    @discardableResult
    func moveNote(
      _ id: UUID,
      toFolderID targetFolderID: UUID?,
      activeFolderID: UUID? = nil
    ) -> Bool {
      guard let note = workspace.notes.first(where: { $0.id == id }),
        targetFolderID == nil
          || workspace.folders.contains(where: { $0.id == targetFolderID })
      else { return false }
      guard !isLockedNoteMembershipChange(noteID: id, targetFolderID: targetFolderID)
      else { return false }
      guard note.folderID != targetFolderID else { return false }

      let sourceFolderID = note.folderID
      let sourceVisibleNotes = workspace.notes(inFolderID: sourceFolderID)
      var updated = workspace
      guard (try? updated.moveNote(id: id, toFolderID: targetFolderID)) != nil else {
        return false
      }

      if activeFolderID == sourceFolderID, updated.selectedNoteID == id,
        let movingIndex = sourceVisibleNotes.firstIndex(where: { $0.id == id })
      {
        let remaining = sourceVisibleNotes.filter { $0.id != id }
        if let nearest = remaining.dropFirst(movingIndex).first ?? remaining.last {
          updated.selectedNoteID = nearest.id
        }
      }

      workspace = updated
      scheduleSave()
      return true
    }

    @discardableResult
    func moveNote(
      _ id: UUID,
      inFolderID folderID: UUID?,
      toVisibleIndex destination: Int
    ) -> Bool {
      var updated = workspace
      guard (try? updated.reorderNote(
        id: id,
        inFolderID: folderID,
        toVisibleIndex: destination
      )) != nil, updated != workspace else {
        return false
      }
      workspace = updated
      scheduleSave()
      return true
    }

    @discardableResult
    func moveToTrash(_ id: UUID, suppressConfirmation: Bool = false) -> Bool {
      guard !isLockedNote(id) else { return false }
      guard let note = workspace.notes.first(where: { $0.id == id }) else {
        return false
      }
      if suppressConfirmation {
        preferences.confirmBeforeMovingNotesToTrash = false
      }
      committedSmartCaptures.removeValue(forKey: id)
      forgetDictationReceipts(for: [id])
      pendingTrashNotes[id] = note
      workspace.deleteNote(id: id)
      saveNow()
      return true
    }

    @discardableResult
    func moveToTrash(
      _ id: UUID,
      activeFolderID: UUID?,
      suppressConfirmation: Bool = false
    ) -> Bool {
      guard !isLockedNote(id) else { return false }
      guard let note = workspace.notes.first(where: { $0.id == id }) else {
        return false
      }
      let sourceFolderID = note.folderID
      let sourceVisibleNotes = workspace.notes(inFolderID: sourceFolderID)
      let selectedWasDeleted = workspace.selectedNoteID == id
      if suppressConfirmation {
        preferences.confirmBeforeMovingNotesToTrash = false
      }
      committedSmartCaptures.removeValue(forKey: id)
      forgetDictationReceipts(for: [id])
      pendingTrashNotes[id] = note
      var updated = workspace
      updated.deleteNote(id: id)
      if selectedWasDeleted, activeFolderID == sourceFolderID,
        let movingIndex = sourceVisibleNotes.firstIndex(where: { $0.id == id })
      {
        let remaining = sourceVisibleNotes.filter { $0.id != id }
        if let nearest = remaining.dropFirst(movingIndex).first ?? remaining.last {
          updated.selectedNoteID = nearest.id
        }
      }
      workspace = updated
      saveNow()
      return true
    }

    func selectAdjacentNote(forward: Bool) {
      let signpostState = FleckPerformanceSignposts.signposter.beginInterval(
        FleckPerformanceSignposts.noteSwitchState
      )
      defer {
        FleckPerformanceSignposts.signposter.endInterval(
          FleckPerformanceSignposts.noteSwitchState,
          signpostState
        )
      }

      workspace.selectAdjacent(forward: forward)
      scheduleSave()
    }

    func selectAdjacentNote(forward: Bool, inFolderID folderID: UUID?) {
      let signpostState = FleckPerformanceSignposts.signposter.beginInterval(
        FleckPerformanceSignposts.noteSwitchState
      )
      defer {
        FleckPerformanceSignposts.signposter.endInterval(
          FleckPerformanceSignposts.noteSwitchState,
          signpostState
        )
      }

      let visible = workspace.notes(inFolderID: folderID)
      guard !visible.isEmpty else { return }
      let currentIndex = visible.firstIndex(where: { $0.id == workspace.selectedNoteID })
      let targetIndex: Int
      if let currentIndex {
        targetIndex = (currentIndex + (forward ? 1 : visible.count - 1)) % visible.count
      } else {
        targetIndex = forward ? 0 : visible.count - 1
      }
      let targetID = visible[targetIndex].id
      guard workspace.selectedNoteID != targetID else { return }
      updateNoteSelection(targetID, countsAsOpen: true)
    }

    func moveNote(_ id: UUID, to destination: Int) {
      workspace.moveNote(id: id, to: destination)
      scheduleSave()
    }

    func togglePinned(_ id: UUID) {
      guard !smartCaptureTransferNoteIDs.contains(id) else { return }
      workspace.togglePinned(id: id)
      scheduleSave()
    }

    func updateSelected(title: String? = nil, body: String? = nil, recordsHumanEdit: Bool = true) {
      guard let id = workspace.selectedNoteID else { return }
      guard !smartCaptureTransferNoteIDs.contains(id) else { return }
      var changed = false
      if let title {
        var updatedWorkspace = workspace
        changed = updatedWorkspace.updateNote(id: id, title: title) == .changed
        if changed {
          workspace = updatedWorkspace
        }
      }
      if let body,
        let note = workspace.notes.first(where: { $0.id == id })
      {
        var updatedWorkspace = workspace
        if updatedWorkspace.updateContent(
          id: id,
          body: body,
          rtf: note.richTextRTF
        ) == .changed {
          workspace = updatedWorkspace
          if recordsHumanEdit && !isDictationWorkspaceWrite {
            lastBodyEdit = (id, dictationWorkspaceGeneration)
          }
          changed = true
        }
      }
      guard changed else { return }
      scheduleSave()
      noteSaveAnalytics.record(.noteEdited)
      if recordsHumanEdit {
        beginHumanNoteSaveTracking()
      }
    }

    var focusedDictationNoteID: UUID? { workspace.selectedNoteID }

    func forgetLearning(noteID: UUID?) {
      if let noteID { vocabularyLearning?.forget(noteID: noteID) }
    }

    /// Focused dictation goes in through the editor, so it is found by its text. A repeat of
    /// the same text elsewhere in the note leaves it unwatched.
    func learnFromFocusedDictation(captureID: UUID, noteID: UUID?, text: String) {
      guard let vocabularyLearning, let noteID,
        let note = workspace.notes.first(where: { $0.id == noteID })
      else { return }
      let body = note.body as NSString
      let inserted = body.range(of: text, options: .literal)
      guard inserted.location != NSNotFound,
        body.range(of: text, options: [.literal, .backwards]) == inserted
      else { return }
      vocabularyLearning.dictationInserted(
        captureID: captureID, noteID: note.id, body: note.body, ranges: [inserted],
        revision: note.revision
      )
    }

    func updateSelected(body: String, richTextRTF: Data?) {
      guard let id = workspace.selectedNoteID else { return }
      guard !smartCaptureTransferNoteIDs.contains(id) else { return }
      var updatedWorkspace = workspace
      guard
        updatedWorkspace.updateContent(id: id, body: body, rtf: richTextRTF)
          == .changed
      else { return }
      if let vocabularyLearning,
        let previous = workspace.notes.first(where: { $0.id == id })?.revision,
        let edited = updatedWorkspace.notes.first(where: { $0.id == id })
      {
        vocabularyLearning.userEdited(
          noteID: id, previousRevision: previous, revision: edited.revision, body: edited.body
        )
      }
      applyContentEdit(updatedWorkspace, noteID: id)
      if !isDictationWorkspaceWrite { lastBodyEdit = (id, dictationWorkspaceGeneration) }
      scheduleSave()
      noteSaveAnalytics.record(.noteEdited)
      beginHumanNoteSaveTracking()
    }

    /// Typing changes a note's text, revision and modification date many times a second.
    /// No Notes view displays the text, revision or modification date while the editor owns
    /// them, so the workspace change is announced once after typing pauses (at most `limit`
    /// into continuous typing) unless the displayed title changed.
    private func applyContentEdit(_ updated: Workspace, noteID: UUID) {
      let previousTitle = workspace.notes.first(where: { $0.id == noteID })?.displayTitle
      let updatedTitle = updated.notes.first(where: { $0.id == noteID })?.displayTitle
      guard previousTitle == updatedTitle else {
        quietWorkspacePublication?.cancel()
        quietWorkspacePublication = nil
        quietWorkspaceHoldStart = nil
        quietHeldRevision = nil
        workspace = updated
        return
      }
      _workspace.announcesChanges = false
      workspace = updated
      _workspace.announcesChanges = true
      quietHeldRevision = updated.notes.first(where: { $0.id == noteID }).map { ($0.id, $0.revision) }
      let now = ContinuousClock.now
      let holdStart = quietWorkspaceHoldStart ?? now
      quietWorkspaceHoldStart = holdStart
      let delay = min(quietWorkspaceHold.pause, quietWorkspaceHold.limit - (now - holdStart))
      quietWorkspacePublication?.cancel()
      quietWorkspacePublication = Task { [weak self] in
        try? await Task.sleep(for: max(delay, .zero))
        guard !Task.isCancelled, let self else { return }
        flushQuietWorkspacePublication()
      }
    }

    /// Announces any workspace change that typing has held back. Every other workspace
    /// assignment announces on its own, so note switches and agent edits never wait.
    func flushQuietWorkspacePublication() {
      guard quietWorkspacePublication != nil else { return }
      quietWorkspacePublication?.cancel()
      quietWorkspacePublication = nil
      quietWorkspaceHoldStart = nil
      quietlyAnnouncedRevision = quietHeldRevision
      quietHeldRevision = nil
      objectWillChange.send()
    }

    /// True when `note`'s current revision reached the views only because a typing pause
    /// released a held announcement, so nothing outside the editor changed it.
    func isQuietlyAnnounced(_ note: Note?) -> Bool {
      guard let note, let announced = quietlyAnnouncedRevision else { return false }
      return announced.noteID == note.id && announced.revision == note.revision
    }

    func updateSelectedRichTextRTF(_ rtf: Data?) {
      guard let body = selectedNote?.body else { return }
      updateSelected(body: body, richTextRTF: rtf)
    }

    func setSelectedTabColor(_ hex: String?) {
      guard let id = workspace.selectedNoteID else { return }
      guard !smartCaptureTransferNoteIDs.contains(id) else { return }
      workspace.setTabColor(id: id, hex: hex)
      scheduleSave()
    }

    func setSelectedTitleFontFamily(_ family: String?) {
      guard let id = workspace.selectedNoteID else { return }
      guard !smartCaptureTransferNoteIDs.contains(id) else { return }
      let originalWorkspace = workspace
      workspace.setTitleFontFamily(id: id, family: family)
      guard workspace != originalWorkspace else { return }
      scheduleSave()
    }

    func setTitleFontFamily(_ family: String?, noteID: UUID, undoManager: UndoManager?) {
      guard !smartCaptureTransferNoteIDs.contains(noteID),
        !pendingRestoreNoteIDs.contains(noteID),
        let note = workspace.notes.first(where: { $0.id == noteID }),
        note.titleFontFamily != family
      else { return }
      let previousFamily = note.titleFontFamily
      workspace.setTitleFontFamily(id: noteID, family: family)
      undoManager?.registerUndo(withTarget: self) { [weak undoManager] state in
        state.setTitleFontFamily(previousFamily, noteID: noteID, undoManager: undoManager)
      }
      undoManager?.setActionName("Change Title Font")
      scheduleSave()
    }

    func toggleList(_ style: MarkdownEditing.ListStyle) {
      guard let note = selectedNote else { return }
      updateSelected(body: MarkdownEditing.togglingList(in: note.body, style: style))
    }

    func updatePreferences(_ update: (inout AppPreferences) -> Void) {
      let originalPreferences = preferences
      update(&preferences)
      guard preferences != originalPreferences else { return }
      scheduleSave()
    }

    func replaceNotesGlassBackground(with url: URL) async throws {
      guard !isUpdatingNotesGlassBackground, !isPersistenceBlocked else { return }
      isUpdatingNotesGlassBackground = true
      defer { isUpdatingNotesGlassBackground = false }
      notesGlassBackgroundImage = try await notesGlassBackgroundStore.replace(with: url)
    }

    func notesGlassBackgroundCropSource() async -> (image: CGImage, crop: CGRect?)? {
      await notesGlassBackgroundStore.loadCropSource()
    }

    func cropNotesGlassBackground(to rect: CGRect) async throws {
      guard !isUpdatingNotesGlassBackground, !isPersistenceBlocked else { return }
      isUpdatingNotesGlassBackground = true
      defer { isUpdatingNotesGlassBackground = false }
      notesGlassBackgroundImage = try await notesGlassBackgroundStore.crop(to: rect)
    }

    func removeNotesGlassBackground() async throws {
      guard !isUpdatingNotesGlassBackground, !isPersistenceBlocked else { return }
      isUpdatingNotesGlassBackground = true
      defer { isUpdatingNotesGlassBackground = false }
      try await notesGlassBackgroundStore.remove()
      notesGlassBackgroundImage = nil
    }

    func persistOnboardingProgress(_ progress: OnboardingProgress) async throws {
      let previous = preferences.onboardingProgress
      preferences.onboardingProgress = progress
      do {
        try await saveNow(transactionOwned: true).value
      } catch {
        if preferences.onboardingProgress == progress {
          preferences.onboardingProgress = previous
        }
        throw error
      }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
      do {
        if enabled {
          try SMAppService.mainApp.register()
        } else {
          try SMAppService.mainApp.unregister()
        }
        updatePreferences { $0.launchAtLogin = enabled }
        saveError = nil
      } catch {
        saveError = "Could not update launch at login: \(error.localizedDescription)"
      }
    }

    @discardableResult
    func saveNow(transactionOwned: Bool = false) -> Task<Void, Error> {
      if let startupMigrationError {
        return Task { throw startupMigrationError }
      }
      flushQuietWorkspacePublication()
      debouncedSaveTask?.cancel()
      markSaveStarted()
      if transactionOwned {
        beginTransactionOwnedSave()
        return Task {
          defer { endTransactionOwnedSave() }
          await waitForSmartCaptureTransfer()
          try await persist(saveSnapshot())
        }
      }
      return Task {
        await waitForPersistenceTransactions()
        try Task.checkCancellation()
        try await persist(saveSnapshot())
      }
    }

    private func saveSmartCaptureTransfer(
      ownerID: UUID, requiresCommit: Bool = false
    ) -> Task<Void, Error> {
      guard startupMigrationError == nil,
        smartCaptureTransferOwnerID == ownerID
      else {
        return Task { throw SmartCaptureTransferBusy() }
      }
      debouncedSaveTask?.cancel()
      markSaveStarted()
      let snapshot = saveSnapshot()
      return Task {
        try await persist(snapshot, requiresCommit: requiresCommit)
      }
    }

    func refreshTrash() async {
      trashRevision &+= 1
      let revision = trashRevision
      do {
        let (notes, changed) = try await Self.refreshedTrash(store, previous: trashedNotes)
        guard revision == trashRevision else { return }
        _trashedNotes.announcesChanges = changed
        trashedNotes = notes
        _trashedNotes.announcesChanges = true
        recordTrashUpdateError(nil)
      } catch {
        guard revision == trashRevision else { return }
        recordTrashUpdateError(error.localizedDescription)
      }
    }

    private nonisolated static func refreshedTrash(
      _ store: LocalStore, previous: [TrashedNote]
    ) async throws -> ([TrashedNote], Bool) {
      let notes = try await store.loadTrash()
      return (notes, notes != previous)
    }

    @discardableResult
    func restore(_ trashedNote: TrashedNote, selectsRestoredNote: Bool = true) -> Task<Void, Never>? {
      guard !isLockedNote(trashedNote.id) else { return nil }
      guard startupMigrationError == nil else { return nil }
      guard pendingRestoreNoteIDs.insert(trashedNote.id).inserted else {
        return nil
      }
      setAgentCapabilityNoteExclusion(trashedNote.id, excluded: true)
      committedSmartCaptures.removeValue(forKey: trashedNote.id)
      forgetDictationReceipts(for: [trashedNote.id])
      debouncedSaveTask?.cancel()
      resetSaveStatus()
      pendingTrashNotes.removeValue(forKey: trashedNote.id)
      trashedNotes.removeAll { $0.id == trashedNote.id }
      let originalNote = workspace.notes.first(where: { $0.id == trashedNote.id })
      let originalSelectedNoteID = workspace.selectedNoteID
      workspace.addRestoredNote(trashedNote.note, selectsRestoredNote: selectsRestoredNote)
      let restoreOperation = self.restoreOperation
      let loadTrashOperation = self.loadTrashOperation
      return Task { @MainActor in
        defer {
          pendingRestoreNoteIDs.remove(trashedNote.id)
          setAgentCapabilityNoteExclusion(trashedNote.id, excluded: false)
        }
        await waitForSmartCaptureTransfer()
        let optimisticWorkspace = workspace
        let preferences = preferences
        let generation = persistenceGeneration
        do {
          let restoreOutcome = try await restoreOperation(
            trashedNote,
            optimisticWorkspace,
            preferences,
            generation
          )
          agentEventMonitoringRuntime?.workspaceDidCommit()
          pendingRestoreNoteIDs.remove(trashedNote.id)
          setAgentCapabilityNoteExclusion(trashedNote.id, excluded: false)

          do {
            trashedNotes = try await loadTrashOperation()
            recordTrashUpdateError(restoreOutcome.trashCleanup == .failed
              ? Self.restoreTrashCleanupFailureMessage
              : nil)
          } catch {
            if restoreOutcome.trashCleanup == .failed {
              if !trashedNotes.contains(where: { $0.id == trashedNote.id }) {
                trashedNotes.append(trashedNote)
              }
              recordTrashUpdateError(Self.restoreTrashCleanupFailureMessage)
            } else {
              recordTrashUpdateError(error.localizedDescription)
            }
          }
          return
        } catch {
          let restoreError = error
          var rolledBackWorkspace = workspace
          if originalNote == nil {
            rolledBackWorkspace.notes.removeAll { $0.id == trashedNote.id }
            if rolledBackWorkspace.selectedNoteID == trashedNote.id {
              rolledBackWorkspace.selectedNoteID = originalSelectedNoteID
              rolledBackWorkspace.ensureNoteExists()
            }
          } else if rolledBackWorkspace.selectedNoteID == trashedNote.id {
            rolledBackWorkspace.selectedNoteID = originalSelectedNoteID
          }
          workspace = rolledBackWorkspace
          do {
            let refreshedTrash = try await loadTrashOperation()
            trashedNotes = refreshedTrash
          } catch {
            if !trashedNotes.contains(where: { $0.id == trashedNote.id }) {
              trashedNotes.append(trashedNote)
            }
          }
          recordTrashUpdateError(restoreError.localizedDescription)
          return
        }
      }
    }

    private func load() async -> Bool {
      do {
        let snapshot = try await store.loadSnapshot()
        committedSmartCaptures.removeAll()
        recentDictationReceipts.removeAll()
        workspace = snapshot.workspace
        preferences = snapshot.preferences.migratingLegacyCleanupModel()
        initialSnapshotSource = snapshot.source
        persistenceGeneration = max(
          persistenceGeneration,
          snapshot.generation
        )
        agentCommitProofs = snapshot.commitProofs
        trashedNotes = try await store.loadTrash()
        saveError = nil
        return true
      } catch {
        isAgentWorkspaceAvailable = false
        saveError = error.localizedDescription
        return false
      }
    }

    /// Called after the library loads and after each committed save.
    var libraryDidChange: (() -> Void)?
    /// Whether an open editor has unsaved typing in the note, or the cursor or a selection in the range.
    var isDictationInUse: (UUID, NSRange) -> Bool = { _, _ in false }
    /// Tells an open editor that the note's next change is a dictation's new wording.
    var willRewordDictation: (UUID) -> Void = { _ in }
    /// Tells the runtime the exact body a dictation is about to publish to the note.
    var dictationWillChange: (UUID, String) -> Void = { _, _ in }
    /// Tells the runtime a capture is about to insert into these notes for the first time.
    var dictationWillInsert: (UUID, Set<UUID>) -> Void = { _, _ in }
    /// Tells the runtime an initial capture insertion failed and was rolled back.
    var dictationInsertionFailed: (UUID) -> Void = { _ in }
    /// Reports a committed dictation so the runtime can own its undo/redo receipt.
    var dictationDidCommit: (DictationUndoReceipt) -> Void = { _ in }
    /// True while a dictation save or its rollback is in flight.
    var dictationSavePending: Bool { dictationSaveCount > 0 }

    /// The notes content filing may index: cheaper than `activeDestinations()`, and never a locked one.
    func filingCandidates() -> [DictationRoutingCandidate] {
      let locked = lockedNoteIDs
      return workspace.notes.filter { !locked.contains($0.id) }.map {
        DictationRoutingCandidate(
          destination: DictationDestination(noteID: $0.id, title: $0.displayTitle),
          semanticContext: $0.body, contentRevision: $0.revision
        )
      }
    }

    var lockedNoteIDs: Set<UUID> {
      pendingRestoreNoteIDs.union(noteAccessTransactionLocks.keys).union(smartCaptureTransferNoteIDs)
    }

    func waitUntilInitialLoad() async {
      guard !hasFinishedInitialLoad else { return }
      await withCheckedContinuation { continuation in
        initialLoadWaiters.append(continuation)
      }
    }

    private func finishInitialLoad() {
      guard !hasFinishedInitialLoad else { return }
      hasFinishedInitialLoad = true
      let waiters = initialLoadWaiters
      initialLoadWaiters.removeAll()
      for waiter in waiters {
        waiter.resume()
      }
      libraryDidChange?()
    }

    private func scheduleSave() {
      guard startupMigrationError == nil else { return }
      debouncedSaveTask?.cancel()
      markSaveStarted()
      scheduledPersistenceTaskCount += 1
      let task = Task {
        defer { finishScheduledPersistenceTask() }
        try await Task.sleep(for: .milliseconds(350))
        await waitForPersistenceTransactions()
        try Task.checkCancellation()
        scheduledSaveOperationCount += 1
        defer { scheduledSaveOperationCount -= 1 }
        try await persist(saveSnapshot())
      }
      debouncedSaveTask = task
    }

    func quiescePersistenceForTesting() async {
      let saveTask = debouncedSaveTask
      if scheduledSaveOperationCount == 0 {
        saveTask?.cancel()
      }
      _ = await saveTask?.result
      debouncedSaveTask = nil

      let statusTask = saveStatusResetTask
      statusTask?.cancel()
      await statusTask?.value
      saveStatusResetTask = nil
      await waitForScheduledPersistenceTasks()
      publishSaveStatus(.idle)
      presentationPendingGeneration = nil
      saveFeedback.reset()
      saveFeedback.settle(persistenceFeedbackOutcome)
    }

    private func finishScheduledPersistenceTask() {
      scheduledPersistenceTaskCount -= 1
      guard scheduledPersistenceTaskCount == 0 else { return }
      let waiters = scheduledPersistenceTaskWaiters
      scheduledPersistenceTaskWaiters.removeAll()
      for waiter in waiters {
        waiter.resume()
      }
    }

    private func waitForScheduledPersistenceTasks() async {
      guard scheduledPersistenceTaskCount > 0 else { return }
      await withCheckedContinuation { continuation in
        scheduledPersistenceTaskWaiters.append(continuation)
      }
    }

    private static func migrationFailureMessage(
      for error: FleckProductMigrationError
    ) -> String {
      switch error {
      case .conflictingWorkspaces(let legacyPath, let canonicalPath):
        "Fleck found data in both \(legacyPath) and \(canonicalPath). "
          + "Close Fleck and resolve those folders before editing."
      case .unsafeLegacyRoot:
        "Fleck could not safely migrate the legacy data folder because it is "
          + "a symbolic link. Restore a normal local folder, then reopen Fleck."
      case .invalidMigratedWorkspace:
        "Fleck could not validate the migrated notes and restored the legacy "
          + "folder. Check the legacy data, then reopen Fleck."
      case .rollbackFailed(let legacyPath, let canonicalPath):
        "Fleck could not finish or roll back migration. Do not edit "
          + "\(legacyPath) or \(canonicalPath) until the folders are resolved."
      case .filesystemFailure:
        "Fleck could not prepare its Application Support folder. Check disk "
          + "access and available space, then reopen Fleck."
      }
    }

    private static let agentCapabilityFailureMessage =
      "Agent workspace is unavailable. Reopen Fleck after resolving capability storage."
    private static let agentEventMonitoringFailureMessage =
      "Event monitoring status is unavailable."
    private static let agentEventMonitoringRefreshFailureMessage =
      "Could not refresh event subscription status. The status shown may be out of date."
    private static let restoreTrashCleanupFailureMessage =
      "The note was restored, but Trash cleanup could not finish. Try again."

    private typealias SaveSnapshot = (
      workspace: Workspace,
      preferences: AppPreferences,
      trashedNotes: [Note],
      generation: UInt64
    )

    private func saveSnapshot() -> SaveSnapshot {
      let signpostState = FleckPerformanceSignposts.signposter.beginInterval(
        FleckPerformanceSignposts.snapshotPreparation
      )
      defer {
        FleckPerformanceSignposts.signposter.endInterval(
          FleckPerformanceSignposts.snapshotPreparation,
          signpostState
        )
      }

      return (
        workspace,
        preferences,
        Array(pendingTrashNotes.values),
        persistenceGeneration
      )
    }

    private func persist(_ snapshot: SaveSnapshot, requiresCommit: Bool = false) async throws {
      activePersistCount += 1
      defer { activePersistCount -= 1 }
      let humanSave = pendingHumanNoteSave.flatMap { pending in
        snapshot.generation >= pending.generation ? pending : nil
      }
      let saveErrorGenerationAtStart = saveErrorGeneration
      let clearsSaveErrorAtStart = canClearSaveError(ownedBy: .persistence)
      do {
        if let beforeSaveOperation {
          await beforeSaveOperation()
        }
        try Task.checkCancellation()
        let result: LocalStoreSnapshotWriteResult
        do {
          let signpostState = FleckPerformanceSignposts.signposter.beginInterval(
            FleckPerformanceSignposts.snapshotSave
          )
          defer {
            FleckPerformanceSignposts.signposter.endInterval(
              FleckPerformanceSignposts.snapshotSave,
              signpostState
            )
          }
          // The queued write persists its snapshot, but feedback belongs to the
          // Notes surface that is visible when the write actually begins.
          let feedbackWriteID = saveFeedback.writeBegan(
            revealAfter: SaveFeedbackPresentation.darkSolidNotesRevealDelay
          )
          defer { saveFeedback.writeEnded(feedbackWriteID) }
          result = try await saveOperation(
            snapshot.workspace,
            snapshot.preferences,
            snapshot.trashedNotes,
            snapshot.generation
          )
        }
        if requiresCommit, result != .committed {
          throw DictationFilingSaveError.superseded
        }
        if result == .committed {
          recordCommittedPersistenceGeneration(snapshot.generation)
          recordCommittedHumanNoteSave(humanSave)
          libraryDidChange?()
        }
      } catch {
        if Task.isCancelled || error is CancellationError {
          throw CancellationError()
        }
        if !(error is DictationFilingSaveError) {
          recordFailedHumanNoteSave(humanSave)
        }
        recordSaveError(error.localizedDescription, owner: .persistence)
        markSaveFailed()
        throw error
      }

      agentEventMonitoringRuntime?.workspaceDidCommit()
      for note in snapshot.trashedNotes {
        pendingTrashNotes.removeValue(forKey: note.id)
      }
      guard !Task.isCancelled else { return }
      var trashRefreshError: Error?
      if !snapshot.trashedNotes.isEmpty {
        do {
          trashedNotes = try await loadTrashOperation()
        } catch {
          guard !Task.isCancelled else { return }
          trashRefreshError = error
        }
      }
      guard !Task.isCancelled else { return }
      let succeededSaveError = trashRefreshError?.localizedDescription
      if saveErrorGeneration == saveErrorGenerationAtStart,
        succeededSaveError != nil || clearsSaveErrorAtStart
      {
        recordSaveError(succeededSaveError, owner: .persistence)
      }
      markSaveSucceeded()
    }

    private func recordCommittedPersistenceGeneration(_ generation: UInt64) {
      if let lastCommittedGeneration = lastCommittedPersistenceGeneration,
        generation < lastCommittedGeneration
      {
        return
      }
      lastCommittedPersistenceGeneration = generation
      if let pendingGeneration = presentationPendingGeneration,
        generation >= pendingGeneration
      {
        presentationPendingGeneration = nil
      }
    }

    private func beginHumanNoteSaveTracking() {
      let analytics = noteSaveAnalytics
      guard let measurement = analytics.beginMeasurement() else {
        pendingHumanNoteSave = nil
        return
      }
      pendingHumanNoteSave = PendingHumanNoteSave(
        measurement: measurement,
        generation: persistenceGeneration
      )
    }

    private func recordCommittedHumanNoteSave(_ pending: PendingHumanNoteSave?) {
      guard let pending, !pending.recordedCommit else { return }
      pending.recordedCommit = true
      if pendingHumanNoteSave === pending { pendingHumanNoteSave = nil }
      let analytics = noteSaveAnalytics
      analytics.recordHumanNoteSaved(during: pending.measurement)
      analytics.recordNoteSaveOutcome(.saved, during: pending.measurement)
    }

    private func recordFailedHumanNoteSave(_ pending: PendingHumanNoteSave?) {
      guard let pending, !pending.recordedFailure, !pending.recordedCommit else { return }
      pending.recordedFailure = true
      noteSaveAnalytics.recordNoteSaveOutcome(.failed, during: pending.measurement)
    }

    func flushPendingPersistenceForAgent() async throws {
      try await resolvePendingPersistenceForAgent(allowKnownDurable: false)
    }

    func flushPendingPersistenceForAgentWrite() async throws {
      try await resolvePendingPersistenceForAgent(allowKnownDurable: true)
    }

    private func resolvePendingPersistenceForAgent(allowKnownDurable: Bool) async throws {
      try await withCheckedThrowingContinuation { continuation in
        let resolution = AgentPersistenceDrainResolution(continuation)
        Task { @MainActor [weak self] in
          do {
            guard let self else {
              throw AgentWorkspaceError(code: .fleckUnavailable)
            }
            try await self.drainPersistenceForAgent(
              allowKnownDurable: allowKnownDurable
            )
            resolution.resolve(.success(()))
          } catch {
            resolution.resolve(.failure(error))
          }
        }
        Task {
          try? await Task.sleep(for: .seconds(2))
          resolution.resolve(
            .failure(
              AgentWorkspaceError(
                code: .fleckUnavailable,
                recoveryAction: "Wait for Fleck to finish saving, then retry."
              )
            )
          )
        }
      }
    }

    func commitAgentWorkspace(
      _ workspace: Workspace,
      expectedGeneration: UInt64,
      commitProof: AgentWorkspaceCommitProof
    ) throws {
      let signpostState = FleckPerformanceSignposts.signposter.beginInterval(
        FleckPerformanceSignposts.agentCommit
      )
      defer {
        FleckPerformanceSignposts.signposter.endInterval(
          FleckPerformanceSignposts.agentCommit,
          signpostState
        )
      }

      guard
        isAgentWorkspaceAvailable,
        persistenceGeneration == expectedGeneration
      else {
        throw AgentWorkspaceError(code: .revisionConflict)
      }
      guard pendingTrashNotes.isEmpty else {
        throw AgentWorkspaceError(
          code: .fleckUnavailable,
          recoveryAction: "Wait for Trash to finish saving, then retry."
        )
      }
      guard smartCaptureTransferNoteIDs.isEmpty else {
        throw AgentWorkspaceError(code: .revisionConflict)
      }
      guard isLockedContextUnchanged(in: self.workspace),
        isLockedContextUnchanged(in: workspace)
      else {
        throw AgentWorkspaceError(code: .revisionConflict)
      }
      debouncedSaveTask?.cancel()
      let committedGeneration = expectedGeneration + 1
      do {
        let result = try snapshotWriter.save(
          workspace: workspace,
          preferences: preferences,
          generation: committedGeneration,
          commitProof: commitProof
        )
        guard result == .committed else {
          throw AgentWorkspaceError(code: .revisionConflict)
        }
      } catch let error as AgentWorkspaceError {
        throw error
      } catch {
        throw AgentWorkspaceError(code: .internalSaveFailure)
      }

      committedSmartCaptures.removeAll()
      recentDictationReceipts.removeAll()
      self.workspace = workspace
      persistenceGeneration = committedGeneration
      recordCommittedPersistenceGeneration(committedGeneration)
      agentCommitProofs.removeAll {
        $0.changeID == commitProof.changeID
      }
      agentCommitProofs.append(commitProof)
      saveError = nil
      markSaveSucceeded()
      agentEventMonitoringRuntime?.workspaceDidCommit()
    }

    func publishAgentFeedback(_ feedback: AgentChangeFeedback) {
      latestAgentFeedback = feedback
      refreshAgentActivity()
      guard preferences.showAgentUpdateBanners else { return }
      if var banner = agentBannerPresentation,
        feedback.createdAt.timeIntervalSince(banner.feedback.createdAt) <= 2
      {
        banner.coalesce(feedback: feedback)
        agentBannerPresentation = banner
      } else {
        agentBannerPresentation = AgentBannerPresentation(feedback: feedback)
      }
    }

    func publishAgentRequestEvent(_ event: AgentRequestEvent) {
      agentActivityIndicator.receive(event)
    }

    func publishAuthenticatedAgentContact(_ profile: AgentIntegrationProfile) {
      guard !profile.isRevoked, let contact = profile.lastConnectedAt,
        let index = agentProfiles.firstIndex(where: { $0.id == profile.id && !$0.isRevoked }),
        agentProfiles[index].lastConnectedAt.map({ $0 < contact }) ?? true
      else { return }
      agentProfiles[index] = agentProfiles[index].recordingContact(at: contact)
    }

    func revealWorkspaceInFinder() {
      NSWorkspace.shared.activateFileViewerSelecting([store.rootURL])
    }

    var isAgentConnectorReady: Bool {
      agentConnectorLifecycleStatus == .ready
    }

    var isAgentConnectorPreparing: Bool {
      agentConnectorLifecycleStatus == .preparing
    }

    var agentConnectorLifecycleMessage: String? {
      agentConnectorLifecycleStatus.failureMessage
    }

    func refreshAgentConnectorStatus() async {
      agentConnectorStatusGeneration &+= 1
      let generation = agentConnectorStatusGeneration
      let preparationRevision = agentConnectorPreparationRevision
      let installed = await Task.detached(priority: .utility) {
        (try? AgentBridgeInstaller.live().verifiedInstalledHelperURL()) != nil
      }.value
      guard generation == agentConnectorStatusGeneration,
        preparationRevision == agentConnectorPreparationRevision,
        agentConnectorPreparationTask == nil
      else { return }
      isAgentConnectorInstalled = installed
      if !installed, agentConnectorLifecycleStatus == .ready {
        agentConnectorLifecycleStatus = .pending
      }
    }

    func prepareAgentConnector(force: Bool = false) async {
      if !force, agentConnectorLifecycleStatus == .ready {
        return
      }
      if let preparation = agentConnectorPreparationTask {
        _ = await preparation.value
        return
      }
      agentConnectorStatusGeneration &+= 1
      agentConnectorPreparationRevision &+= 1
      let revision = agentConnectorPreparationRevision
      let token = UUID()
      agentConnectorPreparationToken = token
      let preparation = Task { @MainActor [weak self] () -> URL? in
        guard let self,
          self.agentConnectorPreparationRevision == revision
        else { return nil }
        self.agentConnectorLifecycleStatus = .preparing
        do {
          let helper = try await self.runAgentConnectorPreparation()
          guard self.agentConnectorPreparationRevision == revision else {
            return nil
          }
          self.agentConnectorStatusGeneration &+= 1
          self.isAgentConnectorInstalled = true
          self.agentConnectorLifecycleStatus = .ready
          return helper
        } catch is CancellationError {
          guard self.agentConnectorPreparationRevision == revision else {
            return nil
          }
          self.agentConnectorStatusGeneration &+= 1
          self.agentConnectorLifecycleStatus = .pending
          return nil
        } catch {
          guard self.agentConnectorPreparationRevision == revision else {
            return nil
          }
          self.agentConnectorStatusGeneration &+= 1
          self.isAgentConnectorInstalled = false
          self.agentConnectorLifecycleStatus = .failed(error.localizedDescription)
          return nil
        }
      }
      agentConnectorPreparationTask = preparation
      _ = await preparation.value
      if agentConnectorPreparationToken == token {
        agentConnectorPreparationTask = nil
      }
    }

    func installAgentBridge() async {
      await prepareAgentConnector(force: true)
    }

    private func runAgentConnectorPreparation() async throws -> URL {
      if let prepareAgentConnectorOperation {
        return try await prepareAgentConnectorOperation()
      }
      return try await AgentBridgeInstaller.live().prepareAsync()
    }

    var cursorInstallRequest: AgentInstallRequest? { cursorSetupFlow.sentRequest }
    var visualStudioCodeInstallRequest: AgentInstallRequest? { visualStudioCodeSetupFlow.sentRequest }

    func setUpCursor(
      profileID: UUID? = nil,
      expectedCapabilities: AgentProfileCapabilities? = nil
    ) async {
      guard agentConnectionPromptStatus != .preparing, !visualStudioCodeSetupFlow.isInFlight else {
        return
      }
      guard isAgentWorkspaceAvailable else {
        if !cursorSetupStatus.isInProgress {
          cursorSetupStatus = .failure
        }
        return
      }
      cursorApplicationUnavailable = false
      await cursorSetupFlow.setUp(
        profileID: profileID,
        validateProfile: agentInstallValidator(
          for: .cursor, profileID: profileID, expectedCapabilities: expectedCapabilities
        )
      )
    }

    func setUpVisualStudioCode(
      profileID: UUID? = nil,
      expectedCapabilities: AgentProfileCapabilities? = nil
    ) async {
      guard agentConnectionPromptStatus != .preparing, !cursorSetupFlow.isInFlight,
        !visualStudioCodeSetupFlow.isInFlight
      else { return }
      guard isAgentWorkspaceAvailable else {
        visualStudioCodeSetupStatus = .failure
        return
      }
      await visualStudioCodeSetupFlow.setUp(
        profileID: profileID,
        validateProfile: agentInstallValidator(
          for: .visualStudioCode, profileID: profileID, expectedCapabilities: expectedCapabilities
        )
      )
    }

    private func agentInstallValidator(
      for client: AgentInstallClient,
      profileID: UUID?,
      expectedCapabilities: AgentProfileCapabilities?
    ) -> AgentInstallSetupFlow.ProfileValidator {
      { [weak self] profile, isNewProfile in
        guard let self, self.isAgentWorkspaceAvailable,
          self.agentProfiles.contains(where: {
            $0.id == profile.id && $0.displayName == client.rawValue && !$0.isRevoked
          }),
          let current = self.capabilityProfile(profile.id)
        else { return false }
        if isNewProfile {
          return current.grantRevision == 0
            && current.allowedCapabilities.isEmpty
            && current.grants.isEmpty
            && !current.allowsEventObservation
        }
        return profileID == profile.id && expectedCapabilities == current
      }
    }

    private func makeAgentInstallFlow(for client: AgentInstallClient) -> AgentInstallSetupFlow {
      AgentInstallSetupFlow(
        client: client,
        prepareConnector: { [weak self] in
          guard let self else { throw CursorSetupFlowError.unavailable }
          if let prepareAgentInstallConnector = self.prepareAgentInstallConnector {
            return try await prepareAgentInstallConnector()
          }
          return try await self.prepareCursorHelper()
        },
        loadActiveProfiles: { [weak self] in
          guard let self, await self.refreshAgentProfiles() else {
            throw CursorSetupFlowError.unavailable
          }
          return self.agentProfiles
        },
        createProfile: { [weak self] in
          guard let self, let profile = await self.addAgentProfile(named: client.rawValue) else {
            throw CursorSetupFlowError.unavailable
          }
          return profile
        },
        openURL: { [weak self] url in
          guard !Task.isCancelled else { return false }
          if let openAgentInstallPrompt = self?.openAgentInstallPrompt {
            return await openAgentInstallPrompt(client, url)
          }
          let workspace = NSWorkspace.shared
          guard let application = workspace.urlForApplication(withBundleIdentifier: client.bundleIdentifier) else {
            if client == .cursor { self?.cursorApplicationUnavailable = true }
            return false
          }
          do {
            _ = try await workspace.open(
              [url], withApplicationAt: application, configuration: .init()
            )
            return true
          } catch {
            return false
          }
        },
        statusChanged: { [weak self] status in
          switch client {
          case .cursor: self?.cursorSetupStatus = status
          case .visualStudioCode: self?.visualStudioCodeSetupStatus = status
          }
        }
      )
    }

    func prepareAgentConnectionPrompt(
      for integration: AgentIntegrationKind,
      profileID: UUID? = nil,
      expectedCapabilities: AgentProfileCapabilities? = nil
    ) async -> String? {
      guard isAgentWorkspaceAvailable, !cursorSetupFlow.isInFlight,
        !visualStudioCodeSetupFlow.isInFlight
      else {
        return nil
      }
      return await agentConnectionPromptFlow.prepare(
        for: integration,
        profileID: profileID
      ) { [weak self] profile, isNewProfile in
        guard let self, self.isAgentWorkspaceAvailable,
          self.agentProfiles.contains(where: { $0.id == profile.id && !$0.isRevoked }),
          let current = self.capabilityProfile(profile.id)
        else { return false }
        if isNewProfile {
          return current.grantRevision == 0
            && current.allowedCapabilities.isEmpty
            && current.grants.isEmpty
            && !current.allowsEventObservation
        }
        return profileID == profile.id && expectedCapabilities == current
      }
    }

    private func prepareCursorHelper() async throws -> URL {
      await refreshAgentConnectorStatus()
      guard !Task.isCancelled else { throw CancellationError() }
      await installAgentBridge()
      guard !Task.isCancelled else { throw CancellationError() }
      guard isAgentConnectorInstalled else {
        throw CursorSetupFlowError.unavailable
      }
      return try AgentBridgeInstaller.live().installedHelperURL
    }

    func cursorManualConfiguration(profileID: UUID) -> String? {
      guard
        isAgentWorkspaceAvailable,
        isAgentConnectorInstalled,
        agentProfiles.contains(where: {
          $0.id == profileID && $0.displayName == "Cursor" && !$0.isRevoked
        }),
        capabilityProfile(profileID) != nil,
        let helperURL = try? AgentBridgeInstaller.live().installedHelperURL
      else { return nil }
      return AgentClientSetup(
        installedHelperURL: helperURL,
        profileID: profileID
      ).cursorManualConfiguration
    }

    func visualStudioCodeManualConfiguration(profileID: UUID) -> String? {
      guard isAgentWorkspaceAvailable, isAgentConnectorInstalled,
        agentProfiles.contains(where: {
          $0.id == profileID && $0.displayName == AgentInstallClient.visualStudioCode.rawValue
            && !$0.isRevoked
        }),
        capabilityProfile(profileID) != nil,
        let helperURL = try? AgentBridgeInstaller.live().installedHelperURL
      else { return nil }
      return AgentClientSetup(installedHelperURL: helperURL, profileID: profileID)
        .visualStudioCodeManualConfiguration
    }

    @discardableResult
    func addAgentProfile(named name: String) async -> AgentIntegrationProfile? {
      do {
        let provisioning = try await agentProfileStore.create(name: name)
        do {
          try await agentProfileProvisionOperation(
            provisioning.profile.id,
            provisioning.credential
          )
          agentCapabilityState = try await agentCapabilityStore.registerEmptyProfile(
            provisioning.profile.id
          )
        } catch {
          do {
            try await agentProfileStore.revoke(profileID: provisioning.profile.id)
          } catch {
            try? await agentProfileStore.revoke(profileID: provisioning.profile.id)
          }
          do {
            try await agentProfileDisconnectOperation(provisioning.profile.id)
          } catch {
            try? await agentProfileDisconnectOperation(provisioning.profile.id)
          }
          throw error
        }
        guard await refreshAgentProfiles() else { return nil }
        agentCleanupError = nil
        return provisioning.profile
      } catch {
        await refreshAgentConnectorStatus()
        agentCleanupError = name == "Cursor"
          ? "Could not prepare the Cursor profile. The manual setup remains available."
          : "Could not add \(name): \(error.localizedDescription)"
        return nil
      }
    }

    @discardableResult
    func renameAgentProfile(_ profile: AgentIntegrationProfile, to name: String?) async -> Bool {
      do {
        _ = try await agentProfileStore.rename(profileID: profile.id, name: name)
        return await refreshAgentProfiles()
      } catch {
        agentCleanupError =
          "Could not rename \(AgentProfilesPresentation.title(profile)): \(error.localizedDescription)"
        return false
      }
    }

    func revokeAgentProfile(_ profile: AgentIntegrationProfile) async {
      var localCleanupFailed = false
      var eventPauseFailed = false
      do {
        try await pauseEventMonitoringSubscriptions(
          profileIDs: [profile.id],
          disposition: .profileRevoked
        )
      } catch {
        agentEventMonitoringError = Self.agentEventMonitoringFailureMessage
        eventPauseFailed = true
      }
      do {
        try await agentProfileStore.revoke(profileID: profile.id)
      } catch {
        localCleanupFailed = true
        agentCleanupError = "Could not revoke \(AgentProfilesPresentation.title(profile)): \(error.localizedDescription)"
      }
      if eventPauseFailed, !localCleanupFailed {
        do {
          try await pauseEventMonitoringSubscriptions(
            profileIDs: [profile.id],
            disposition: .profileRevoked
          )
        } catch {
          agentEventMonitoringError = Self.agentEventMonitoringFailureMessage
        }
      }
      await refreshAgentProfiles()
      await refreshAgentEventMonitoring()
      guard !agentProfiles.contains(where: { $0.id == profile.id }) else { return }
      do {
        try await agentProfileDisconnectOperation(profile.id)
        if !localCleanupFailed {
          agentCleanupError = nil
        }
      } catch {
        await refreshAgentConnectorStatus()
        agentCleanupError =
          "\(AgentProfilesPresentation.title(profile)) is revoked, but its helper credential could not be removed."
      }
    }

    @discardableResult
    func refreshAgentProfiles() async -> Bool {
      do {
        let loaded = try await agentProfileStore.activeProfiles()
        let lastContacts = Dictionary(agentProfiles.compactMap { profile in
          profile.lastConnectedAt.map { (profile.id, $0) }
        }, uniquingKeysWith: { max($0, $1) })
        agentProfiles = loaded.map { profile in
          guard let contact = lastContacts[profile.id],
            profile.lastConnectedAt.map({ $0 < contact }) ?? true
          else { return profile }
          return profile.recordingContact(at: contact)
        }
        let activeIDs = Set(agentProfiles.map(\.id))
        agentActivityIndicator.retainProfiles(activeIDs)
        return true
      } catch {
        agentCleanupError = "Could not load agent profiles: \(error.localizedDescription)"
        return false
      }
    }

    func refreshAgentActivity() {
      agentActivityRequestGeneration &+= 1
      guard agentActivityRefreshTask == nil else { return }
      let load = loadAgentActivityOperation
      agentActivityRefreshTask = Task { [weak self] in
        while let workspace = self?.workspace, let generation = self?.agentActivityRefreshGeneration {
          let records = await Self.changedActivity(load, workspace: workspace, previous: self?.agentActivity ?? [])
          guard let self else { return }
          guard generation == self.agentActivityRefreshGeneration else { continue }
          self.agentActivityRefreshTask = nil
          if let records { self.agentActivity = records }
          return
        }
      }
    }

    private nonisolated static func changedActivity(
      _ load: LoadAgentActivityOperation, workspace: Workspace, previous: [AgentActivityRecord]
    ) async -> [AgentActivityRecord]? {
      let records = await load(workspace)
      return records == previous ? nil : records
    }

    private var agentActivityRefreshGeneration: (UInt64, UInt64, UInt64) {
      (agentActivityWorkspaceGeneration, agentActivityPrivacyGeneration, agentActivityRequestGeneration)
    }

    func waitForAgentActivityRefresh() async {
      await agentActivityRefreshTask?.value
    }

    func clearAgentActivity() {
      do {
        try agentActivityStore.clearVisibleActivity()
        refreshAgentActivity()
        agentActivity = []
      } catch {
        agentCleanupError = "Could not clear Agent Activity: \(error.localizedDescription)"
      }
    }

    func undoAgentChange(_ record: AgentActivityRecord) async {
      guard let note = workspace.notes.first(where: { $0.id == record.noteID }) else { return }
      select(note.id)
      selectedNoteRevealCount += 1
      let service = AgentCommandService(
        state: self,
        profileStore: agentProfileStore,
        activityStore: agentActivityStore,
        capabilityAuthority: agentCapabilityAuthority,
        taskHandleCodec: agentProfileStore.taskHandleCodec
      )
      do {
        _ = try await service.executeLocalUndo(
          changeID: record.changeID,
          expectedRevision: note.revision,
          operationID: UUID()
        )
        refreshAgentActivity()
      } catch {
        agentCleanupError = "Undo was not safe: \(error.localizedDescription)"
      }
    }

    func undoLatestAgentChange() async {
      guard let feedback = agentBannerPresentation?.feedback,
        let record = agentActivityStore.record(id: feedback.changeID)
      else { return }
      await undoAgentChange(record)
    }

    func agentSetupSnippet(profileID: UUID) -> String? {
      try? AgentBridgeInstaller.live().setupSnippet(profileID: profileID)
    }

    private func drainPersistenceForAgent(allowKnownDurable: Bool) async throws {
      while true {
        await waitForPersistenceTransactions()
        debouncedSaveTask?.cancel()
        if allowKnownDurable,
          let lastCommittedGeneration = lastCommittedPersistenceGeneration,
          lastCommittedGeneration == persistenceGeneration,
          pendingTrashNotes.isEmpty,
          startupMigrationError == nil,
          saveError == nil,
          activePersistCount == 0
        {
          if saveStatus == .saving {
            markSaveSucceeded()
          }
          return
        }
        let generation = persistenceGeneration
        do {
          try await saveNow(transactionOwned: true).value
        } catch is CancellationError {
          continue
        } catch {
          throw AgentWorkspaceError(
            code: .fleckUnavailable,
            recoveryAction: "Resolve the Fleck save error, then retry."
          )
        }
        guard
          generation == persistenceGeneration,
          pendingTrashNotes.isEmpty
        else {
          continue
        }
        return
      }
    }

    private func rollbackSmartCapture(
      noteID: UUID,
      insertedNote: Note,
      originalNote: Note,
      createdInbox: Bool
    ) {
      if let index = workspace.notes.firstIndex(where: { $0.id == noteID }),
        workspace.notes[index] == insertedNote
      {
        if createdInbox, workspace.selectedNoteID != noteID {
          workspace.notes.remove(at: index)
        } else {
          workspace.notes[index] = originalNote
        }
        return
      }
      guard pendingTrashNotes[noteID] == insertedNote else { return }
      if createdInbox {
        pendingTrashNotes.removeValue(forKey: noteID)
      } else {
        pendingTrashNotes[noteID] = originalNote
      }
    }

    private func rollbackSmartCaptureMove(
      source: Note,
      attemptedSource: Note,
      destination: Note,
      attemptedDestination: Note
    ) {
      if let index = workspace.notes.firstIndex(where: { $0.id == source.id }),
        workspace.notes[index] == attemptedSource
      {
        workspace.notes[index] = source
      }
      if let index = workspace.notes.firstIndex(where: { $0.id == destination.id }),
        workspace.notes[index] == attemptedDestination
      {
        workspace.notes[index] = destination
      }
    }

    private func publishDictationWillChange(
      to targetNotes: [Note], from current: Workspace, noteIDs: Set<UUID>
    ) {
      for note in targetNotes where noteIDs.contains(note.id) {
        guard let previous = current.notes.first(where: { $0.id == note.id }) else {
          dictationWillChange(note.id, note.body)
          continue
        }
        if !previous.body.utf8.elementsEqual(note.body.utf8)
          || previous.richTextRTF != note.richTextRTF
        {
          dictationWillChange(note.id, note.body)
        }
      }
    }

    private func mergedDictationBefore(
      existing: DictationUndoReceipt?, currentBefore: [Note]
    ) -> [Note] {
      var before = existing?.before ?? []
      let knownIDs = existing?.noteIDs ?? []
      for note in currentBefore where !knownIDs.contains(note.id) {
        before.append(note)
      }
      return before
    }

    private func mergedDictationAfter(
      existing: DictationUndoReceipt?, updated: [Note]
    ) -> [Note] {
      var after = existing?.after ?? []
      for note in updated {
        if let index = after.firstIndex(where: { $0.id == note.id }) {
          after[index] = note
        } else {
          after.append(note)
        }
      }
      return after
    }

    private func applyingDictationSnapshots(
      _ target: [Note], to workspace: Workspace
    ) -> Workspace {
      var updated = workspace
      for snapshot in target {
        updated.updateContent(id: snapshot.id, body: snapshot.body, rtf: snapshot.richTextRTF)
      }
      return updated
    }

    private func redoneFilingCommit(
      _ filing: DictationFilingCommit, captureID: UUID, cleanedSuffix: String?, in workspace: Workspace
    ) -> DictationFilingCommit? {
      let effective = filing.insertions
      if let cleanedSuffix {
        guard effective.count == 1, let insertion = effective.first,
          let note = workspace.notes.first(where: { $0.id == insertion.noteID }),
          !cleanedSuffix.isEmpty,
          insertion.location == note.body.utf16.count - cleanedSuffix.utf16.count,
          note.body.utf8.suffix(cleanedSuffix.utf8.count).elementsEqual(cleanedSuffix.utf8)
        else { return nil }
        return DictationFilingCommit(
          captureID: captureID, inputDigest: filing.inputDigest,
          insertions: [.init(
            noteID: note.id, noteRevision: note.revision, location: insertion.location,
            length: cleanedSuffix.utf16.count, digest: DictationFilingLedger.digest(cleanedSuffix)
          )]
        )
      }
      var insertions: [DictationFilingInsertion] = []
      for insertion in effective {
        guard let note = workspace.notes.first(where: { $0.id == insertion.noteID }),
          insertion.location >= 0, insertion.length > 0,
          insertion.location <= note.body.utf16.count,
          insertion.length <= note.body.utf16.count - insertion.location
        else { return nil }
        let substring = (note.body as NSString).substring(
          with: NSRange(location: insertion.location, length: insertion.length)
        )
        guard DictationFilingLedger.digest(substring) == insertion.digest else { return nil }
        insertions.append(DictationFilingInsertion(
          noteID: insertion.noteID,
          noteRevision: note.revision,
          location: insertion.location,
          length: insertion.length,
          digest: insertion.digest
        ))
      }
      guard !insertions.isEmpty else { return nil }
      let hasDuplicateReviewNote = insertions.first.map { first in
        insertions.dropFirst().contains { $0.noteID == first.noteID }
      } ?? false
      let review = filing.review != nil && !hasDuplicateReviewNote ? filing.review : nil
      return DictationFilingCommit(
        captureID: captureID,
        state: .committed,
        inputDigest: filing.inputDigest,
        insertions: insertions,
        review: review
      )
    }

    private func recentDictationReceipt(for captureID: UUID) -> DictationUndoReceipt? {
      recentDictationReceipts.first { $0.captureID == captureID }?.receipt
    }

    private func rememberDictationReceipt(_ receipt: DictationUndoReceipt) {
      recentDictationReceipts.removeAll { $0.captureID == receipt.captureID }
      recentDictationReceipts.append(
        RecentDictationReceipt(captureID: receipt.captureID, receipt: receipt)
      )
      let overflow = recentDictationReceipts.count - Self.recentDictationReceiptLimit
      if overflow > 0 {
        recentDictationReceipts.removeFirst(overflow)
      }
    }

    private func forgetDictationReceipt(_ captureID: UUID) {
      recentDictationReceipts.removeAll { $0.captureID == captureID }
    }

    private func forgetDictationReceipts(for noteIDs: Set<UUID>) {
      recentDictationReceipts.removeAll {
        !$0.receipt.noteIDs.isDisjoint(with: noteIDs)
      }
    }

    private func beginDictationSave() {
      dictationSaveCount += 1
    }

    private func endDictationSave() {
      dictationSaveCount -= 1
    }

    func writeDictationWorkspace(_ write: () -> Void) {
      let previous = isDictationWorkspaceWrite
      isDictationWorkspaceWrite = true
      defer { isDictationWorkspaceWrite = previous }
      write()
    }

    private func beginAwaitedSave() {
      awaitedSaveCount += 1
    }

    private func endAwaitedSave() {
      awaitedSaveCount -= 1
      resumePersistenceTransactionWaitersIfIdle()
    }

    private func beginTransactionOwnedSave() {
      transactionOwnedSaveCount += 1
    }

    private func endTransactionOwnedSave() {
      transactionOwnedSaveCount -= 1
      resumePersistenceTransactionWaitersIfIdle()
    }

    private func resumePersistenceTransactionWaitersIfIdle() {
      guard awaitedSaveCount == 0, transactionOwnedSaveCount == 0 else { return }
      let waiters = persistenceTransactionWaiters
      persistenceTransactionWaiters.removeAll()
      for waiter in waiters {
        waiter.resume()
      }
    }

    private func waitForPersistenceTransactions() async {
      while awaitedSaveCount > 0 || transactionOwnedSaveCount > 0 {
        await withCheckedContinuation { continuation in
          persistenceTransactionWaiters.append(continuation)
        }
      }
    }

    private func removingSuffix(_ suffix: String, from richTextRTF: Data?) -> Data? {
      guard
        let richTextRTF,
        let attributed = try? NSMutableAttributedString(
          data: richTextRTF,
          options: [.documentType: NSAttributedString.DocumentType.rtf],
          documentAttributes: nil
        ),
        attributed.string.hasSuffix(suffix)
      else { return nil }
      let suffixLength = suffix.utf16.count
      attributed.deleteCharacters(
        in: NSRange(location: attributed.length - suffixLength, length: suffixLength)
      )
      return try? attributed.data(
        from: NSRange(location: 0, length: attributed.length),
        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
      )
    }

    private func markSaveStarted() {
      saveStatusResetTask?.cancel()
      publishSaveStatus(.saving)
      presentationPendingGeneration = persistenceGeneration
      saveFeedback.changesScheduled()
    }

    private func markSaveSucceeded() {
      publishSaveStatus(.saved)
      saveFeedback.settle(persistenceFeedbackOutcome)
      saveStatusResetTask?.cancel()
      scheduledPersistenceTaskCount += 1
      saveStatusResetTask = Task {
        defer { finishScheduledPersistenceTask() }
        try? await Task.sleep(for: .seconds(1.2))
        guard !Task.isCancelled else { return }
        publishSaveStatus(.idle)
      }
    }

    private func markSaveFailed() {
      resetSaveStatus()
      saveFeedback.settle(persistenceFeedbackOutcome)
    }

    private func resetSaveStatus() {
      saveStatusResetTask?.cancel()
      publishSaveStatus(.idle)
    }

    private func publishSaveStatus(_ status: SaveStatus) {
      guard saveStatus != status else { return }
      saveStatus = status
    }

    private func validFolderIDOrUnfiled(_ folderID: UUID?) -> UUID? {
      guard let folderID else { return nil }
      return workspace.folders.contains(where: { $0.id == folderID }) ? folderID : nil
    }
  }

  private final class AgentPersistenceDrainResolution: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?

    init(_ continuation: CheckedContinuation<Void, Error>) {
      self.continuation = continuation
    }

    func resolve(_ result: Result<Void, Error>) {
      let continuation = lock.withLock {
        defer { self.continuation = nil }
        return self.continuation
      }
      continuation?.resume(with: result)
    }
  }
#endif
