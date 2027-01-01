#if os(macOS)
  import AppKit
  import Combine
  import SwiftUI
  import FleckAgentProtocol
  import FleckCore
import FleckFiling
  import os

  struct FleckStartupContext {
    let applicationSupportURL: URL
    let migrationError: FleckProductMigrationError?
    let isFreshInstall: Bool

    init(outcome: FleckProductMigrationOutcome) {
      if case .freshInstall = outcome {
        isFreshInstall = true
      } else {
        isFreshInstall = false
      }
      switch outcome {
      case .freshInstall(let url), .migrated(let url), .alreadyMigrated(let url):
        applicationSupportURL = url
        migrationError = nil
      case .failed(let url, let error):
        applicationSupportURL = url
        migrationError = error
      }
    }
  }

  @MainActor
  enum FleckMark {
    enum LoadResult {
      case image(NSImage)
      case missingPackagedResource
    }

    final class Loader {
      private let resourceURL: URL?
      private let isPackagedApp: Bool
      private var cachedImage: NSImage?

      init(resourceURL: URL?, isPackagedApp: Bool) {
        self.resourceURL = resourceURL
        self.isPackagedApp = isPackagedApp
      }

      func load(template: Bool) -> LoadResult {
        if let cachedImage {
          return .image(renderedCopy(of: cachedImage, template: template))
        }
        if let resourceURL,
          let data = try? Data(
            contentsOf: resourceURL.appendingPathComponent("fleck-mark.png")
          ),
          let image = NSImage(data: data)
        {
          cachedImage = image
          return .image(renderedCopy(of: image, template: template))
        }
        guard !isPackagedApp,
          let fallback = NSImage(systemSymbolName: "note.text", accessibilityDescription: "Fleck")
        else {
          return .missingPackagedResource
        }
        fallback.isTemplate = template
        return .image(fallback)
      }

      private func renderedCopy(of image: NSImage, template: Bool) -> NSImage {
        let copy = image.copy() as! NSImage
        copy.isTemplate = template
        if template {
          copy.size = NSSize(width: 18, height: 18)
        }
        return copy
      }
    }

    private static let productionLoader = Loader(
      resourceURL: Bundle.main.resourceURL,
      isPackagedApp: Bundle.main.bundleURL.pathExtension.lowercased() == "app"
    )

    static func load(template: Bool) -> LoadResult {
      productionLoader.load(template: template)
    }

    static func load(
      template: Bool,
      resourceURL: URL?,
      isPackagedApp: Bool
    ) -> LoadResult {
      Loader(resourceURL: resourceURL, isPackagedApp: isPackagedApp)
        .load(template: template)
    }
  }

  @main
  struct FleckApp: App {
    @NSApplicationDelegateAdaptor(FleckAppDelegate.self) private var appDelegate
    @StateObject private var appState: AppState
    @StateObject private var updateController: AppUpdateController
    #if FLECK_APPLE_DICTATION_ONLY
      @StateObject private var toolbarDictation = AppleToolbarDictation()
      @StateObject private var settingsNavigation = SettingsNavigationRuntime()
    #else
      @StateObject private var dictationRuntime: DictationRuntime
      @StateObject private var onboarding: OnboardingCoordinator
    #endif
    @StateObject private var menuPanelGeometry = MenuPanelGeometryStore()
    private let agentRuntime: AgentIPCRuntime
    private let statusItemContextMenuController: StatusItemContextMenuController
    private let pinnedNotesSession: PinnedNotesSession

    init() {
      let updateController = AppUpdateController()
      _updateController = StateObject(wrappedValue: updateController)
      let statusItemContextMenuController = StatusItemContextMenuController()
      statusItemContextMenuController.bindUpdateController(updateController)
      self.statusItemContextMenuController = statusItemContextMenuController
      let applicationSupportParent = FileManager.default.urls(
        for: .applicationSupportDirectory,
        in: .userDomainMask
      )[0]
      let replaySupport: URL?
      #if DEBUG && CLEAN_DICTATION_ENHANCED_CANDIDATE
        replaySupport = DebugDictationAudioReplay.configureForLaunch()?.supportURL
      #else
        replaySupport = nil
      #endif
      let startup = replaySupport.map { FleckStartupContext(outcome: .freshInstall($0)) }
        ?? FleckStartupContext(
          outcome: FleckProductMigration(
            applicationSupportParent: applicationSupportParent
          ).prepare()
        )
      let appSupport = startup.applicationSupportURL
      pinnedNotesSession = PinnedNotesSession(applicationSupportURL: appSupport)
      let agentProfileStore = AgentProfileStore(
        profilesURL: appSupport
          .appendingPathComponent("AgentIntegrations", isDirectory: true)
          .appendingPathComponent("profiles.json")
      )
      let agentActivityStore = AgentActivityStore(rootURL: appSupport)
      let capabilityDirectory = appSupport
        .appendingPathComponent("AgentIntegrations", isDirectory: true)
      let agentCapabilityStore = AgentCapabilityStore(
        capabilitiesURL: capabilityDirectory.appendingPathComponent(
          "capabilities.json"
        ),
        previousCapabilitiesURL: capabilityDirectory.appendingPathComponent(
          "capabilities.previous.json"
        )
      )
      let agentCapabilityAuthority = AgentCapabilityAuthority(store: agentCapabilityStore)
      let localStore = LocalStore(rootURL: appSupport)
      let agentEventMonitoringRuntime = AgentEventMonitoringRuntime.production(
        applicationSupportURL: appSupport,
        localStore: localStore,
        profileStore: agentProfileStore,
        authority: agentCapabilityAuthority
      )
      let appState = AppState(
        store: localStore,
        agentProfileStore: agentProfileStore,
        agentActivityStore: agentActivityStore,
        agentCapabilityStore: agentCapabilityStore,
        agentCapabilityAuthority: agentCapabilityAuthority,
        agentEventMonitoringRuntime: agentEventMonitoringRuntime,
        automaticallyPreparesAgentConnector: replaySupport == nil,
        startupMigrationError: startup.migrationError
      )
      let agentService = AgentCommandService(
        state: appState,
        profileStore: agentProfileStore,
        activityStore: agentActivityStore,
        capabilityAuthority: agentCapabilityAuthority,
        eventRuntime: agentEventMonitoringRuntime,
        taskHandleCodec: agentProfileStore.taskHandleCodec
      )
      let provisionCredential: AgentProfileStore.ProvisionCredential = { id, bearer in
        try await AgentBridgeInstaller.live().provisionAsync(profileID: id, token: bearer)
      }
      let agentServer = AgentIPCServer(
        endpointURL: appSupport
          .appendingPathComponent("AgentBridge", isDirectory: true)
          .appendingPathComponent("fleck.sock"),
        retryCredentialMigration: { [isReplay = replaySupport != nil] id in
          guard !isReplay else { return }
          await agentProfileStore.migrateLegacyProfile(id, provision: provisionCredential)
        },
        executeWithDisposition: { profileID, credential, command in
          try await agentService.executeForIPC(
            profileID: profileID,
            credential: credential,
            command: command
          )
        }
      )
      agentRuntime = AgentIPCRuntime(
        appState: appState,
        server: agentServer,
        afterStart: { [isReplay = replaySupport != nil] in
          guard !isReplay else { return }
          await agentProfileStore.migrateLegacyProfiles(provision: provisionCredential)
        }
      )
      _appState = StateObject(wrappedValue: appState)
      #if !FLECK_APPLE_DICTATION_ONLY
      let dictationRuntime = DictationRuntime(
        appState: appState,
        applicationSupportURL: appSupport
      )
      let onboarding = OnboardingCoordinator(
        appState: appState,
        dictationRuntime: dictationRuntime
      )
      _dictationRuntime = StateObject(wrappedValue: dictationRuntime)
      _onboarding = StateObject(wrappedValue: onboarding)
      #endif
      let analytics = UsageAnalytics.shared
      if startup.isFreshInstall { analytics.noteFreshInstall() }
      let installDate = try? appSupport.resourceValues(forKeys: [.creationDateKey]).creationDate
      let processStart = UsageAnalytics.processStartDate()
      DispatchQueue.main.async {
        UsageAnalytics.shared.noteAppLaunch(
          installedAt: installDate,
          launchDuration: processStart.map { .seconds(Date().timeIntervalSince($0)) }
        )
      }
    }

    var body: some Scene {
      MenuBarExtra {
        Group {
          #if FLECK_APPLE_DICTATION_ONLY
            NotesPanel(dictationRuntime: toolbarDictation)
          #else
            FleckMenuBarRoot(
          onboarding: onboarding,
          dictationRuntime: dictationRuntime
        )
          #endif
        }
          .environmentObject(appState)
          .environment(\.menuPanelGeometryStore, menuPanelGeometry)
          .environment(\.pinnedNotesSession, pinnedNotesSession)
          .environment(\.appUpdateController, updateController)
          .fleckTheme(appState)
          .focusEffectDisabled()
      }
      label: {
        DictationSettingsEnvironmentBridge(
          runtime: settingsRuntime,
          statusItemContextMenuController: statusItemContextMenuController
        ) {
          Group {
            switch FleckMark.load(template: true) {
            case .image(let mark):
              Image(nsImage: mark)
            case .missingPackagedResource:
              Text("!")
                .accessibilityLabel("Fleck mark missing")
            }
          }
          .accessibilityLabel("Fleck")
          .modifier(PinnedNotesLaunch(gateState: pinnedNotesGateState, restore: restorePinnedNotes))
          #if !FLECK_APPLE_DICTATION_ONLY
          .modifier(OnboardingLaunch(onboarding: onboarding))
          #endif
          #if DEBUG && CLEAN_DICTATION_ENHANCED_CANDIDATE
          .task {
            await DebugDictationAudioReplay.active?.drive(runtime: dictationRuntime, appState: appState)
          }
          #endif
        }
        .environment(\.pinnedNotesSession, pinnedNotesSession)
      }
      .menuBarExtraStyle(.window)

      Window("Fleck", id: "pinned-notes") {
        Group {
          #if FLECK_APPLE_DICTATION_ONLY
            FleckPinnedNotesRoot(dictationRuntime: toolbarDictation)
          #else
            FleckPinnedNotesRoot(
          onboarding: onboarding,
          dictationRuntime: dictationRuntime
        )
          #endif
        }
          .environmentObject(appState)
          .environment(\.appUpdateController, updateController)
          .environment(\.pinnedNotesSession, pinnedNotesSession)
          .fleckTheme(appState)
          .background(FloatingWindowConfigurator(isFloating: pinnedWindowFloats))
          .focusEffectDisabled()
      }
      .windowResizability(.contentSize)
      .commands {
        #if !FLECK_APPLE_DICTATION_ONLY
        CommandMenu("Dictation") {
          Button(dictationRuntime.recoveryCommand.title) {
            Task { await dictationRuntime.performRecoveryAction() }
          }
          .keyboardShortcut("r", modifiers: [.command, .shift])
          .disabled(!dictationRuntime.recoveryCommand.isEnabled)
          if let chooser = dictationRuntime.inboxChooser {
            Menu(chooser.menuTitle) {
              DictationChooserItems(chooser: chooser) { presentedChooser, noteID in
                Task {
                  await dictationRuntime.chooseInboxDestination(presentedChooser, noteID: noteID)
                }
              }
            }
          }
        }
        #endif
        CommandMenu("Editor") {
          Button("Link to Note…") {
            NSApp.sendAction(
              #selector(ListAwareTextView.requestNoteLinkFromMenu(_:)),
              to: nil,
              from: nil
            )
          }
          .keyboardShortcut("k", modifiers: .command)
          Button("Open Note Link") {
            NSApp.sendAction(
              #selector(ListAwareTextView.openNoteLinkFromMenu(_:)),
              to: nil,
              from: nil
            )
          }
          Button("Update Note Link Labels") {
            NSApp.sendAction(
              #selector(ListAwareTextView.relabelStaleNoteLinksFromMenu(_:)),
              to: nil,
              from: nil
            )
          }
        }
      }

      Self.settingsScene {
        Self.settingsSceneContent(runtime: settingsRuntime, appState: appState,
          updateController: updateController)
      }

      Window("Changelog", id: FleckChangelogWindow.identifier) {
        let baseTheme = appState.themeSnapshot
        let theme = appState.preferences.notesSolidTheme == nil
          ? baseTheme
          : SettingsPaperStyle.snapshot(baseTheme, preferences: appState.preferences)
        FleckChangelogWindowView(
          chromeAppearance: appState.preferences.chromeAppearance,
          glassStyle: appState.preferences.monochromeGlassStyle,
          panelOpacity: appState.preferences.panelOpacity
        )
          .fleckTheme(appState, snapshot: theme)
          .focusEffectDisabled()
      }
      .defaultSize(width: 760, height: 820)
      .windowResizability(.contentMinSize)
    }

    private var pinnedWindowFloats: Bool {
      #if FLECK_APPLE_DICTATION_ONLY
        true
      #else
        onboarding.gateState != .required
      #endif
    }

    private var pinnedNotesGateState: OnboardingGateState {
      #if FLECK_APPLE_DICTATION_ONLY
        appState.isPersistenceBlocked ? .blocked("Notes are unavailable.") : .complete
      #else
        onboarding.gateState
      #endif
    }

    private func restorePinnedNotes(sceneActions: PinnedNotesSceneActions) async {
      #if FLECK_APPLE_DICTATION_ONLY
      await appState.waitUntilInitialLoad()
      guard !Task.isCancelled, appState.initialSnapshotSource != nil else { return }
      #endif
      pinnedNotesSession.restore(
        gateState: pinnedNotesGateState,
        selectNote: { noteID in
          if noteID != appState.workspace.selectedNoteID,
            appState.workspace.notes.contains(where: { $0.id == noteID })
          {
            appState.select(noteID)
          }
        },
        selectedNoteID: { [appState] in appState.workspace.selectedNoteID }
      ) {
        RestoredPinnedNotesTheme(appState: appState) {
          #if FLECK_APPLE_DICTATION_ONLY
          FleckPinnedNotesRoot(isRestored: true, dictationRuntime: toolbarDictation)
          #else
          FleckPinnedNotesRoot(
            isRestored: true, onboarding: onboarding, dictationRuntime: dictationRuntime)
          #endif
        }
        .environmentObject(appState)
        .environment(\.appUpdateController, updateController)
        .environment(\.pinnedNotesSession, pinnedNotesSession)
        .environment(\.pinnedNotesSceneActions, sceneActions)
        .focusEffectDisabled()
      }
    }

    private var settingsRuntime: SettingsNavigationRuntime {
      #if FLECK_APPLE_DICTATION_ONLY
        settingsNavigation
      #else
        dictationRuntime
      #endif
    }

    static func settingsScene<Content: View>(@ViewBuilder content: () -> Content) -> some Scene {
      Settings(content: content)
        .defaultSize(width: 840, height: 600)
        .windowResizability(.contentMinSize)
        .windowToolbarStyle(.unifiedCompact)
    }

    @ViewBuilder
    static func settingsSceneContent(runtime: SettingsNavigationRuntime,
      appState: AppState, updateController: AppUpdateController? = nil) -> some View
    {
      let content = SettingsView(runtime: runtime, updateController: updateController)
        .environmentObject(appState)
        .fleckTheme(appState, snapshot: SettingsPaperStyle.snapshot(
          appState.themeSnapshot, preferences: appState.preferences
        ))
        .frame(
          minWidth: 760,
          idealWidth: 840,
          minHeight: 520,
          idealHeight: 600
        )
        .focusEffectDisabled()
        .toolbarBackground(.hidden, for: .windowToolbar)
      if #available(macOS 15, *) {
        content.toolbar(removing: .title)
      } else {
        content
      }
    }
  }

  #if CLEAN_DICTATION_ENHANCED_CANDIDATE
    @MainActor
    final class DictationEnhancedCandidateComposition {
      let modelManager: EnhancedModelManager
      let installer: any AdmittedModelInstalling
      let adaptiveInference: AdaptiveEnhancedSpeechInference
      let vocabularyCheck: VocabularyAudioCheck

      private let monitor: DictationResourcePressureMonitor
      private let activationInferenceFactory: @MainActor () -> any EnhancedSpeechInferring
      private let verifiedLoadState: @MainActor () -> EnhancedModelVerifiedLoadState
      private let specializationLedger: ParakeetSpecializationLedger
      private let unloadCleanup: @MainActor @Sendable (String) async -> Void
      private var preparationSubscription: AnyCancellable?
      let replayModelReady: PendingDictationReadySignal

      init(
        applicationSupportURL: URL,
        pendingDictationModelID: String? = nil,
        profile: DictationResourceProfile = .current(),
        inference: (any EnhancedSpeechInferring)? = nil,
        snapshot: @escaping @MainActor () -> DictationResourceSnapshot = {
          DictationResourceSnapshot.current()
        },
        sleeper: @escaping @MainActor (Duration) async throws -> Void = { duration in
          try await Task.sleep(for: duration)
        },
        verifiedLoadState: (@MainActor () -> EnhancedModelVerifiedLoadState)? = nil,
        systemMemoryPressure: (@MainActor () -> DictationMemoryPressure?)? = nil,
        unloadCleanup: @escaping @MainActor @Sendable (String) async -> Void = {
          await DictationCleanupModel.shared?.unload(cause: $0)
        }
      ) {
        let monitor = systemMemoryPressure.map {
          DictationResourcePressureMonitor(snapshot: snapshot, systemMemoryPressure: $0)
        } ?? DictationResourcePressureMonitor(snapshot: snapshot)
        self.unloadCleanup = unloadCleanup
        let replayModelReady = PendingDictationReadySignal()
        self.replayModelReady = replayModelReady
        let specializationLedger = ParakeetSpecializationLedger(
          applicationSupportURL: applicationSupportURL
        )
        let vocabularyStore = PersonalDictionaryStore(rootURL: applicationSupportURL)
        let vocabularyCheck = VocabularyAudioCheck(
          dictionary: { try? await vocabularyStore.snapshotForCapture() },
          editLearning: { VocabularyEditLearner.replacementPolicy(store: vocabularyStore) }
        )
        let adaptiveInference = AdaptiveEnhancedSpeechInference(
          inference: inference ?? FluidEnhancedSpeechInference(vocabularyCheck: vocabularyCheck),
          profile: profile,
          policy: DictationRuntimePolicy.policy(
            memoryBytes: profile.installedMemoryBytes
          ),
          snapshot: { monitor.currentSnapshot() },
          sleeper: sleeper,
          loadCompleted: { repositoryURL, duration in
            specializationLedger.recordSuccessfulLoad(of: repositoryURL, duration: duration)
          },
          pendingReplayStateChanged: { replayModelReady.notify() }
        )
        let activationInferenceFactory: @MainActor () -> any EnhancedSpeechInferring = {
          adaptiveInference
        }
        let activation = ParakeetTDTTestActivation.make(
          applicationSupportURL: applicationSupportURL,
          modelMutationWillBegin: { await adaptiveInference.forceCold() },
          makeInference: activationInferenceFactory,
          pendingDictationModelID: pendingDictationModelID,
          refreshRunsStartupAndCalibration: false,
          companion: FilingModelFetcher.shared
        )
        let modelManager = activation.manager
        self.modelManager = modelManager
        self.installer = activation.installer
        self.adaptiveInference = adaptiveInference
        self.vocabularyCheck = vocabularyCheck
        self.monitor = monitor
        self.specializationLedger = specializationLedger
        self.activationInferenceFactory = activationInferenceFactory
        self.verifiedLoadState = verifiedLoadState ?? { [weak modelManager] in
          modelManager?.verifiedLoadState ?? .unavailable
        }
      }

      static func appleReplayIsViable(
        speechAuthorized: Bool,
        sampleCount: Int,
        sampleRate: Int,
        recognizerReady: @MainActor () -> Bool
      ) -> Bool {
        speechAuthorized && sampleCount <= 60 * sampleRate && recognizerReady()
      }

      func makeActivationInferenceForTesting() -> any EnhancedSpeechInferring {
        activationInferenceFactory()
      }

      func makeEnhancedCapture(
        permissions: DictationPermissionController,
        microphoneUID: String? = nil,
        microphoneSelectionChanged: @escaping @MainActor (
          MicrophoneSelection
        ) -> Void = { _ in },
        makeAudio: (@MainActor (
          EnhancedAudioConfiguration
        ) throws -> any EnhancedAudioCapturing)? = nil,
        recommendStandard: @escaping @MainActor () -> Void = {},
        isStoredRecording: Bool = false,
        defersColdRecording: Bool = false,
        windowPolicy: EnhancedAudioWindowPolicy = .default,
        appleRecognizerReady: @escaping @MainActor () -> Bool = {
          LegacyAppleSpeechSession.canReplayOnDevice()
        }
      ) -> EnhancedSpeechCapture {
        let modelManager = modelManager
        let adaptiveInference = adaptiveInference
        let verifiedLoadState = verifiedLoadState
        let canReplayWithApple: @MainActor (Int, Int) -> Bool = { sampleCount, rate in
          Self.appleReplayIsViable(
            speechAuthorized: permissions.currentSpeechStatus == .authorized,
            sampleCount: sampleCount,
            sampleRate: rate,
            recognizerReady: appleRecognizerReady
          )
        }
        let replayWithApple: @MainActor ([Float], Int) async throws -> String? = { samples, rate in
          guard canReplayWithApple(samples.count, rate) else {
            return nil
          }
          #if DEBUG
          DebugDictationAudioReplay.active?.recordAppleFallback()
          #endif
          let result = try await LegacyAppleSpeechSession.replayAuthorized(samples, sampleRate: rate)
          #if DEBUG
          DebugDictationAudioReplay.active?.recordAppleFallback(recognizedText: result.map {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          })
          #endif
          return result
        }
        if let makeAudio {
          return EnhancedSpeechCapture(
            verifiedLoadState: verifiedLoadState,
            requestPermission: { engine in
              if isStoredRecording { return .granted }
              return await permissions.requestAccess(
                for: engine,
                after: .toolbarMicrophone
              )
            },
            microphoneUID: microphoneUID,
            microphoneSelectionChanged: microphoneSelectionChanged,
            makeInference: {
              if isStoredRecording { return adaptiveInference.residentReplayInference() }
              return adaptiveInference
            },
            makeAudio: makeAudio,
            markRepairRequired: { [weak modelManager] message, repositoryURL in
              modelManager?.markInferenceLoadFailure(
                message: message,
                failedRepositoryURL: repositoryURL
              )
            },
            recommendStandard: recommendStandard,
            replayWithApple: replayWithApple,
            canReplayWithApple: canReplayWithApple,
            defersColdRecording: defersColdRecording,
            windowPolicy: windowPolicy
          )
        }
        return EnhancedSpeechCapture(
          modelManager: modelManager,
          permissions: permissions,
          microphoneUID: microphoneUID,
          microphoneSelectionChanged: microphoneSelectionChanged,
          makeInference: { adaptiveInference },
          recommendStandard: recommendStandard,
          replayWithApple: replayWithApple,
          canReplayWithApple: canReplayWithApple,
          defersColdRecording: defersColdRecording,
          windowPolicy: windowPolicy
        )
      }

      func startResourceMonitoring(
        settings: AdmittedModelSettingsViewModel,
        onSystemPower: (@MainActor @Sendable (DictationSystemPowerPhase) -> Void)? = nil,
        onResourcesNormal: (@MainActor @Sendable () -> Void)? = nil
      ) {
        let adaptiveInference = adaptiveInference
        let specializationLedger = specializationLedger
        let modelManager = modelManager
        let verifiedLoadState = verifiedLoadState
        let warmUp: @MainActor @Sendable () -> Void = {
          guard settings.presentation.allowsEnhancedPreference, modelManager.state == .ready,
            case .ready(let repositoryURL) = verifiedLoadState()
          else { return }
          adaptiveInference.prepareInBackground(
            from: repositoryURL,
            specializeWithoutRetention: !specializationLedger.expectsSpecializedModel(
              at: repositoryURL
            )
          )
        }
        let unloadCleanup = unloadCleanup
        monitor.start(
          onForceCold: { [weak self] in await self?.releaseForResources() },
          onSystemPower: { phase in
            if phase == .willSleep { Task { await unloadCleanup("sleep") } }
            onSystemPower?(phase)
          },
          onResourcesNormal: onResourcesNormal
        )
        preparationSubscription = Publishers.CombineLatest(
          settings.$presentation.map(\.allowsEnhancedPreference).removeDuplicates(),
          modelManager.$state.map { $0 == .ready }.removeDuplicates()
        )
        .sink { _, _ in
          Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            warmUp()
          }
        }
      }

      var allowsCleanup: Bool { monitor.allowsCleanup }

      var memoryDescription: String { monitor.memoryDescription }

      func stopResourceMonitoring() {
        preparationSubscription?.cancel()
        preparationSubscription = nil
        monitor.stop()
      }

      func preparePendingDictationModel() {
        guard case .ready(let repositoryURL) = verifiedLoadState() else { return }
        adaptiveInference.prepareForPendingReplay(from: repositoryURL)
      }

      func pendingDictationModelIsReady() -> Bool {
        guard case .ready(let repositoryURL) = verifiedLoadState() else { return false }
        return adaptiveInference.canReplayResidentModel(from: repositoryURL)
      }

      /// The voice model steps aside for any strain. Cleanup stays unless memory is critical, because
      /// unloading it drops the dictation it is rewording.
      func releaseForResources() async {
        if allowsCleanup {
          await adaptiveInference.forceCold()
        } else {
          await forceCold(cleanupCause: "memory-critical")
        }
      }

      func forceCold(cleanupCause: String = "quit") async {
        async let cleanup: Void = unloadCleanup(cleanupCause)
        await adaptiveInference.forceCold()
        await cleanup
      }
    }
  #endif

  #if !FLECK_APPLE_DICTATION_ONLY
  struct DictationToolbarPresentation: Equatable {
    enum PrimaryAction: Equatable {
      case start
      case finish
    }

    let primaryLabel: String
    let primaryAction: PrimaryAction?
    let canCancel: Bool

    init(phase: DictationPhase) {
      switch phase {
      case .idle, .saved, .failed:
        primaryLabel = "Start Dictation"
        primaryAction = .start
        canCancel = false
      case .arming, .listening:
        primaryLabel = "Finish Dictation"
        primaryAction = .finish
        canCancel = true
      case .finalizing:
        primaryLabel = "Finalizing Dictation"
        primaryAction = nil
        canCancel = true
      case .cleaning:
        primaryLabel = "Cleaning Dictation"
        primaryAction = nil
        canCancel = true
      case .routing:
        primaryLabel = "Routing Dictation"
        primaryAction = nil
        canCancel = true
      }
    }
  }

  struct DictationRecoveryCommandPresentation: Equatable {
    let title: String
    let isEnabled: Bool
  }

  struct DictationCaptureFailurePresentation: Equatable {
    let message: String
    let actions: [DictationSystemSettingsAction]
  }

  private struct DictationHistoryWindowContent: View {
    struct NoteMembership: Equatable {
      let count: Int
      let firstID: UUID?
    }

    struct Appearance: Equatable {
      var theme: FleckThemeSnapshot
      let chrome: FleckChromeAppearance

      init(theme: FleckThemeSnapshot, preferences: AppPreferences) {
        var base = theme
        base.notesSolidTheme = preferences.notesSolidTheme
        self.theme = DictationHistoryPalette.resolvedTheme(base, customColors: preferences.customColors)
        chrome = preferences.chromeAppearance
      }
    }

    let history: DictationHistoryController
    let appearanceUpdates: AnyPublisher<Appearance, Never>
    let noteIDUpdates: AnyPublisher<Set<UUID>?, Never>
    let inboxChooserUpdates: Published<DictationCapsuleChooser?>.Publisher
    let onChooseInboxDestination: (DictationCapsuleChooser, UUID?) -> Void
    let onOpenDestination: (UUID) -> Void
    @State var appearance: Appearance
    @State var liveNoteIDs: Set<UUID>?
    @State private var inboxChooser: DictationCapsuleChooser? = nil

    var body: some View {
      DictationHistoryView(
        history: history,
        notesChrome: NotesSolidChrome(theme: appearance.theme, appearance: appearance.chrome),
        liveNoteIDs: liveNoteIDs,
        inboxChooser: inboxChooser,
        onChooseInboxDestination: onChooseInboxDestination,
        onOpenDestination: onOpenDestination
      )
      .frame(minWidth: 680, minHeight: 490)
      .ignoresSafeArea(.container, edges: .top)
      .environment(\.fleckThemeSnapshot, appearance.theme)
      .environment(\.colorScheme, appearance.theme.colorScheme)
      .onReceive(appearanceUpdates) { appearance = $0 }
      .onReceive(noteIDUpdates) { liveNoteIDs = $0 }
      .onReceive(inboxChooserUpdates) { inboxChooser = $0 }
    }
  }

  @MainActor
  final class DictationRuntime: ObservableObject {
    static let usesPeriodicObservation = false
    static let failureCapsuleDuration = Duration.seconds(3)

    static func writeCopyText(_ text: String, to pasteboard: NSPasteboard = .general) -> Bool {
      pasteboard.clearContents()
      return pasteboard.setString(text, forType: .string)
    }

    private enum CapsuleOwner: Equatable {
      case idle
      case dictation
    }

    private enum CapsuleUpdate {
      case coordinator(DictationCoordinatorEvent)
      case preflightFailure(String, DictationCapsuleFailureKind?)
    }

    private final class ObserverToken: @unchecked Sendable {
      let value: NSObjectProtocol

      init(_ value: NSObjectProtocol) {
        self.value = value
      }
    }

    let modelManager: DictationModelCapability
    let admittedModelSettingsViewModel: AdmittedModelSettingsViewModel
    let cleanupAdmittedModelSettingsViewModel: AdmittedModelSettingsViewModel?
    let engineProvider: any SpeechEngineProviding
    let coordinator: DictationCoordinator
    let shortcutController: GlobalHoldShortcut
    private let systemEvents: any DictationSystemEventObserving
    private let pendingDictations: PendingDictationQueue?
    var capsuleController: DictationCapsuleController {
      if let presentedCapsule { return presentedCapsule }
      let controller = DictationCapsuleController(
        reduceMotionProvider: { [weak self] in
          AppMotion.isReduced(
            system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            app: self?.appState?.preferences.reduceMotionInFleck ?? false
          )
        },
        theme: appState?.themeSnapshot ?? .initial,
        requiresPaperArtwork: true
      )
      presentedCapsule = controller
      configureCapsuleInteraction(controller)
      if capsuleDock != .bottom { controller.setDock(capsuleDock) }
      return controller
    }
    let historyController: DictationHistoryController
    let dictationHistory: DictationUndoHistory
    let personalDictionaryStore: PersonalDictionaryStore
    let personalDictionarySettingsViewModel: PersonalDictionarySettingsViewModel

    @Published private(set) var phase = DictationPhase.idle
    let savedDestinations = PassthroughSubject<DictationDestination, Never>()
    @Published private(set) var modifierMonitorState = ModifierMonitorState.stopped
    @Published private(set) var isInputMonitoringNoticeDismissed = false
    @Published private(set) var availability: DictationAvailability
    @Published private(set) var inboxChooser: DictationCapsuleChooser?
    private var validInboxChooser: DictationCapsuleChooser?
    @Published private(set) var recoveryAction: DictationCapsuleAction?
    @Published private(set) var recoveryActionInFlight = false
    @Published private(set) var captureFailure: DictationCaptureFailurePresentation?
    @Published private(set) var settingsRouteRevision: UInt64 = 0
    private(set) var pendingSettingsSection: SettingsSection?
    private(set) var currentCapsuleStatus: DictationCapsuleStatus?

    private weak var appState: AppState?
    private let permissionController: DictationPermissionController
    private let editorRegistry: DictationEditorRegistry
    private let availabilityProvider:
      @MainActor (
        AdmittedModelSettingsPresentation?, DictationPermissionStatuses?
      ) -> DictationAvailability
    private let readPermissionStatuses: (@MainActor () async -> DictationPermissionStatuses)?
    private var availabilityRevision: UInt64 = 0
    private let capsuleSleeper: @MainActor (Duration) async -> Void
    private let stopResourceMonitoring: @MainActor () -> Void
    private let forceEnhancedInferenceCold: @MainActor () async -> Void
    private let escapeRegistrar: any EscapeHotKeyRegistering
    private let scheduleEscapeCancellation:
      @MainActor (@escaping @MainActor () async -> Void) -> Void
    private var desiredModifier: DictationModifierKey?
    private var needsModifierApplication = false
    private(set) var presentedCapsule: DictationCapsuleController?
    private var capsuleOwner: CapsuleOwner?
    private static let pillLogger = Logger(subsystem: "com.harryjin.fleck", category: "pill")
    private static let tracesPillTriggers = ProcessInfo.processInfo.environment["FLECK_PILL_TRIGGER_TRACE"] == "1"
    @Published private(set) var parkedPillHeld = false
    private var capsuleDock = DictationCapsuleDock.bottom
    private var appliedCapsuleEnabled: Bool?
    private var capsuleReturnTask: Task<Void, Never>?
    private var capsuleGeneration: UInt64 = 0
    private var preloadCapsuleUpdate: CapsuleUpdate?
    private var lastCoordinatorEvent: DictationCoordinatorEvent?
    private var activeOwnership: DictationShortcutOwnership?
    private var escapeAttemptedSessionID: UUID?
    private var escapeBoundSessionID: UUID?
    private var escapeCancellationRequestedSessionID: UUID?
    private var openSettingsBridge: (@MainActor () -> Void)?
    private var openNotesBridge: (@MainActor () -> Void)?
    private var startupAssessmentTask: Task<Void, Never>?
    private var initialLoadSynchronizationTask: Task<Void, Never>?
    private var terminalSynchronizationTask: Task<Void, Never>?
    private var shutdownTask: Task<Void, Never>?
    private var historyWindowController: NSWindowController?
    private var terminationObserver: ObserverToken?
    private var activationObserver: ObserverToken?
    private var inboxMenuObservers: [ObserverToken] = []
    private var trackingMenus: Set<ObjectIdentifier> = []
    private var replayWakePendingAfterInboxChoice = false
    private var cleanupPresentationSubscription: AnyCancellable?
    private var themeSnapshotSubscription: AnyCancellable?
    private var dictationUndoKeyMonitor: Any?
    #if CLEAN_DICTATION_ENHANCED_CANDIDATE
      private var captureEngine: DictationSpeechEngine?
      private var captureReachedListening = false
    #endif
    private(set) var shutdownCount = 0

    convenience init(
      appState: AppState,
      applicationSupportURL: URL = AgentBridgeEndpoint.applicationSupportURL(),
      modifierMonitor: any ModifierKeyMonitoring = ModifierKeyEventTap()
    ) {
      #if CLEAN_DICTATION_ENHANCED_CANDIDATE
        let enhancedComposition = DictationEnhancedCandidateComposition(
          applicationSupportURL: applicationSupportURL,
          pendingDictationModelID: appState.preferences.pendingDictationModelID
        )
        let modelManager = enhancedComposition.modelManager
        let admittedModelInstaller = enhancedComposition.installer
      #else
        let modelManager = DictationModelCapability()
        let admittedModelInstaller = makeAdmittedModelInstaller()
      #endif
      let admittedModelSettingsViewModel = AdmittedModelSettingsViewModel(
        installer: admittedModelInstaller
      )
      let personalDictionaryStore = PersonalDictionaryStore(rootURL: applicationSupportURL)
      let personalDictionarySettingsViewModel = PersonalDictionarySettingsViewModel(
        store: personalDictionaryStore
      )
      let historyStore = DictationHistoryStore(rootURL: applicationSupportURL)
      let historyController = DictationHistoryController(store: historyStore)
      let pendingDictations = PendingDictationQueue(
        store: PendingDictationStore(rootURL: applicationSupportURL),
        isFiled: { [weak appState] id in
          appState?.workspace.dictationFilingLedger.commits.contains {
            $0.captureID == id
          } ?? false
        },
        canReplay: {
          #if CLEAN_DICTATION_ENHANCED_CANDIDATE
            return modelManager.state == .ready
              && admittedModelSettingsViewModel.presentation.allowsEnhancedPreference
              && enhancedComposition.pendingDictationModelIsReady()
          #else
            return false
          #endif
        },
        prepare: { [weak appState] in
          await appState?.waitUntilInitialLoad()
        },
        requestModelLoad: {
          #if CLEAN_DICTATION_ENHANCED_CANDIDATE
            enhancedComposition.preparePendingDictationModel()
          #endif
        },
        canRequestModelLoad: {
          #if CLEAN_DICTATION_ENHANCED_CANDIDATE
            return modelManager.state == .ready
              && admittedModelSettingsViewModel.presentation.allowsEnhancedPreference
          #else
            return false
          #endif
        },
        publish: { [weak historyController] entries in
          historyController?.setPendingDictations(entries)
        }
      )
      historyController.configurePendingRecordings(
        recording: { [weak pendingDictations] id in await pendingDictations?.recording(for: id) },
        rawRecording: { [weak pendingDictations] id in await pendingDictations?.rawRecording(for: id) },
        discard: { [weak pendingDictations] id in await pendingDictations?.discard(id) ?? false },
        discardAll: { [weak pendingDictations] in await pendingDictations?.discardAll() }
      )
      #if DEBUG && CLEAN_DICTATION_ENHANCED_CANDIDATE
        let debugReplay = DebugDictationAudioReplay.active
        let permissionController = debugReplay?.permissions ?? DictationPermissionController()
        let selectedModifierMonitor = debugReplay.map { $0.monitor as any ModifierKeyMonitoring }
          ?? modifierMonitor
        let selectedEscapeRegistrar = debugReplay.map { $0.escapeRegistrar as any EscapeHotKeyRegistering }
          ?? EscapeHotKeyRegistrar()
      #else
        let permissionController = DictationPermissionController()
        let selectedModifierMonitor = modifierMonitor
        let selectedEscapeRegistrar = EscapeHotKeyRegistrar()
      #endif
      let editorRegistry = DictationEditorRegistry()
      appState.isDictationInUse = { [weak editorRegistry] in editorRegistry?.isInUse($1, ofNote: $0) ?? false }
      appState.willRewordDictation = { [weak editorRegistry] in editorRegistry?.rewordsNextEdit(ofNote: $0) }

      #if CLEAN_DICTATION_ENHANCED_CANDIDATE
        let makeEnhancedCapture: @MainActor (UUID?) -> (any SpeechEngine)? = { [weak appState] captureID in
          var makeAudio: (@MainActor (EnhancedAudioConfiguration) throws -> any EnhancedAudioCapturing)?
          #if DEBUG
            if let debugReplay {
              makeAudio = { _ in debugReplay.makeAudio(engine: .enhancedLocal) }
            } else {
              makeAudio = nil
            }
          #else
            makeAudio = nil
          #endif
          let storedSamples: [Float]?
          if let captureID {
            storedSamples = pendingDictations.takeReplaySamples(for: captureID)
          } else {
            storedSamples = nil
          }
          if let samples = storedSamples {
            makeAudio = { _ in StoredDictationAudio(samples: samples) }
          }
          let capture = enhancedComposition.makeEnhancedCapture(
            permissions: permissionController,
            microphoneUID: appState?.preferences.dictationMicrophoneUID,
            makeAudio: makeAudio,
            isStoredRecording: storedSamples != nil,
            defersColdRecording: storedSamples == nil,
            windowPolicy: ProcessInfo.processInfo.environment["FLECK_DICTATION_VERIFIED_WINDOWS"] == "1"
              ? .verifiedOverlapWindows
              : .default
          )
          capture.isUsingStoredAudio = storedSamples != nil
          return capture
        }
      #else
        let makeEnhancedCapture: @MainActor (UUID?) -> (any SpeechEngine)? = { _ in nil }
      #endif

      let engineProvider = DictationSpeechEngineProvider(
        permissionController: permissionController,
        microphoneUID: { [weak appState] in
          appState?.preferences.dictationMicrophoneUID
        },
        makeEnhancedCapture: makeEnhancedCapture
      )
      #if CLEAN_DICTATION_ENHANCED_CANDIDATE
        let filingEngine: (any FilingDeciding)? = FilingModelFetcher.shared?.engine
          ?? ContentFilingService.bundledModels.map(FilingEngine.init(directory:))
      #else
        let filingEngine: (any FilingDeciding)? = ContentFilingService.bundledModels.map(FilingEngine.init(directory:))
      #endif
      let contentFiling = ContentFilingService(
        engine: filingEngine,
        locked: { [weak appState] in await MainActor.run { appState?.lockedNoteIDs ?? [] } }
      )
      appState.libraryDidChange = { [weak appState] in
        contentFiling.libraryChanged { await MainActor.run { appState?.filingCandidates() ?? [] } }
      }
      appState.libraryDidChange?()
      let destinationRouter: any DestinationRouting = TopicAwareDictationRouter(adjudicator: nil)
        .filing(contentFiling)
      let boundedCleaner = BoundedDictationCleanup(clock: .live)
      let captureCleaner: any IncrementalDictationCleaning
      #if DEBUG && CLEAN_DICTATION_ENHANCED_CANDIDATE
        if debugReplay?.bypassCleanup == true { captureCleaner = DebugDictationAudioReplay.RawOnly() }
        else { captureCleaner = boundedCleaner }
      #else
        captureCleaner = boundedCleaner
      #endif
      let titledResolver = PersonalDictionaryTranscriptResolver().withNoteTitles {
        [weak appState] in
        await MainActor.run { appState?.workspace.notes.map(\.displayTitle) ?? [] }
      }.withEditLearning {
        VocabularyEditLearner.replacementPolicy(store: personalDictionaryStore)
      }
      #if CLEAN_DICTATION_ENHANCED_CANDIDATE
        let dictionaryResolver = titledResolver.withAudioDecision {
          [check = enhancedComposition.vocabularyCheck] text in await check.decision(for: text)
        }
      #else
        let dictionaryResolver = titledResolver
      #endif
      let processing = StreamingDictationProcessor(
        makeSource: { configuration in
          let engine = try await engineProvider.engineForCapture(
            preferred: configuration.engine,
            captureID: configuration.captureID
          )
          #if CLEAN_DICTATION_ENHANCED_CANDIDATE
            if let capture = engine as? EnhancedSpeechCapture, !capture.isUsingStoredAudio {
              capture.requiresCheckpoint = { [weak pendingDictations] in
                pendingDictations?.requiresCheckpoint == true
              }
              capture.shouldDeferRecording = { [weak pendingDictations] in
                guard configuration.mode == .smartCapture,
                  let pendingDictations
                else { return false }
                return await pendingDictations.hasEarlierReplayableAutomaticWork(
                  excluding: configuration.captureID
                )
              }
              pendingDictations.checkpointActiveRecording = { [weak capture] in
                await capture?.checkpointForQuit()
              }
              capture.checkpointColdRecording = { [weak pendingDictations] recording in
                await pendingDictations?.checkpoint(
                  recording,
                  id: configuration.captureID,
                  automaticallyFiles: configuration.mode == .smartCapture
                ) ?? false
              }
            }
          #endif
          return AppleSpeechStreamingAdapter(
            engine: engine,
            holdAuthorization: configuration.holdAuthorization
          )
        },
        dictionaryResolver: dictionaryResolver,
        cleaner: captureCleaner,
        runtime: nil,
        dictionarySnapshot: { try await personalDictionaryStore.snapshotForCapture() }
      )
      let coordinator = DictationCoordinator(
        engineProvider: engineProvider,
        preferredEngine: { [weak appState, admittedModelSettingsViewModel, modelManager] in
#if CLEAN_DICTATION_ENHANCED_CANDIDATE
          let enhancedRuntimeHealthy = modelManager.state == .ready
#else
          let enhancedRuntimeHealthy = true
#endif
          return Self.effectiveEngine(
            preference: appState?.preferences.dictationSpeechEngine,
            presentation: admittedModelSettingsViewModel.presentation,
            enhancedRuntimeHealthy: enhancedRuntimeHealthy
          )
        },
        cleaner: boundedCleaner,
        router: destinationRouter,
        saver: appState,
        historyController: historyController,
        offersInboxReview: false,
        historyEnabled: { [weak appState] in
          appState?.preferences.dictationHistoryEnabled ?? true
        },
        processing: processing
      )
      coordinator.setPendingDictationQueue(pendingDictations)
      coordinator.onFilingUndone = { contentFiling.recordUndo(of: $1, captureID: $0) }
      pendingDictations.replayer = coordinator
      #if CLEAN_DICTATION_ENHANCED_CANDIDATE
        enhancedComposition.replayModelReady.handler = { [weak pendingDictations, weak coordinator] in
          guard let pendingDictations, pendingDictations.hasPending,
            coordinator?.replayingPendingDictationID == nil
          else { return }
          Task { @MainActor in await pendingDictations.drain() }
        }
      #endif
      let diagnosticExporter = DictationDiagnosticExporter.configured(
        environment: ProcessInfo.processInfo.environment
      )
      if let diagnosticExporter {
        coordinator.setDiagnosticObserver { observation in
          diagnosticExporter.submit(observation)
        }
      }
      #if DEBUG && CLEAN_DICTATION_ENHANCED_CANDIDATE
      if let debugReplay {
        coordinator.setDiagnosticObserver { observation in
          diagnosticExporter?.submit(observation)
          debugReplay.record(observation)
        }
      }
      #endif
      let shortcutController = GlobalHoldShortcut(
        handler: coordinator,
        capturePreference: { [weak appState] in
          appState?.preferences.dictationCapturePreference ?? .automatic
        },
        editorProvider: { [weak editorRegistry] in
          editorRegistry?.focusedEditor()
        },
        destinationProvider: { [weak appState] in
          appState?.selectedNote.map {
            DictationDestination(noteID: $0.id, title: $0.displayTitle)
          }
        },
        monitor: selectedModifierMonitor,
        escapeRegistrar: selectedEscapeRegistrar,
        onRegistrationError: { [weak appState] error in
          appState?.saveError = "Dictation shortcut: \(Self.shortcutMessage(error))"
        }
      )
      let startupAssessment: @MainActor () async -> Void = {
        await admittedModelSettingsViewModel.refresh()
      }

      #if CLEAN_DICTATION_ENHANCED_CANDIDATE
        let startResourceMonitoring: @MainActor () -> Void = {
          enhancedComposition.startResourceMonitoring(
            settings: admittedModelSettingsViewModel,
            onResourcesNormal: { [weak pendingDictations] in
              guard let pendingDictations, pendingDictations.hasPending else { return }
              pendingDictations.resetReplayFailures()
              Task { @MainActor in await pendingDictations.drain() }
            }
          )
        }
        let stopResourceMonitoring: @MainActor () -> Void = {
          enhancedComposition.stopResourceMonitoring()
        }
        let forceEnhancedInferenceCold: @MainActor () async -> Void = {
          await enhancedComposition.forceCold()
        }
      #else
        let startResourceMonitoring: @MainActor () -> Void = {}
        let stopResourceMonitoring: @MainActor () -> Void = {}
        let forceEnhancedInferenceCold: @MainActor () async -> Void = {}
      #endif

      self.init(
        appState: appState,
        modelManager: modelManager,
        engineProvider: engineProvider,
        coordinator: coordinator,
        shortcutController: shortcutController,
        historyController: historyController,
        permissionController: permissionController,
        editorRegistry: editorRegistry,
        startupAssessment: startupAssessment,
        admittedModelSettingsViewModel: admittedModelSettingsViewModel,
        personalDictionaryStore: personalDictionaryStore,
        personalDictionarySettingsViewModel: personalDictionarySettingsViewModel,
        startResourceMonitoring: startResourceMonitoring,
        stopResourceMonitoring: stopResourceMonitoring,
        forceEnhancedInferenceCold: forceEnhancedInferenceCold,
        pendingDictations: pendingDictations
      )
      #if CLEAN_DICTATION_ENHANCED_CANDIDATE
        FilingModelFetcher.shared?.start(
          voice: modelManager.$state.map { $0 == .ready },
          isDictationBusy: { [weak coordinator] in
            switch coordinator?.phase {
            case .arming, .listening, .finalizing, .cleaning, .routing: true
            default: false
            }
          },
          onChange: { [weak appState] in appState?.libraryDidChange?() }
        )
        if let cleanup = DictationCleanupModel.shared {
          FilingModelFetcher.shared?.onRemove = { await cleanup.remove() }
          coordinator.noteCleanTimeout = ModelNoteCleaner.budget + .seconds(1)
          Task { @MainActor [weak appState, weak coordinator] in
            await appState?.waitUntilInitialLoad()
            guard let appState else { return }
            cleanup.start(
              choice: appState.preferences.improvesDictationWording,
              voice: modelManager.$state.map { $0 == .ready },
              isDictationBusy: { [weak coordinator] in
                switch coordinator?.phase {
                case .arming, .listening, .finalizing, .cleaning, .routing: true
                default: false
                }
              },
              mayLoad: { enhancedComposition.allowsCleanup },
              memory: { enhancedComposition.memoryDescription },
              setCleaner: { [weak coordinator] in coordinator?.setNoteCleaner($0) }
            )
          }
        }
      #endif
    }

    init(
      appState: AppState,
      modelManager: DictationModelCapability,
      engineProvider: any SpeechEngineProviding,
      coordinator: DictationCoordinator,
      shortcutController: GlobalHoldShortcut,
      capsuleController: DictationCapsuleController? = nil,
      historyController: DictationHistoryController,
      permissionController: DictationPermissionController,
      editorRegistry: DictationEditorRegistry,
      startupAssessment: @escaping @MainActor () async -> Void,
      admittedModelSettingsViewModel: AdmittedModelSettingsViewModel? = nil,
      cleanupAdmittedModelSettingsViewModel: AdmittedModelSettingsViewModel? = nil,
      personalDictionaryStore: PersonalDictionaryStore? = nil,
      personalDictionarySettingsViewModel: PersonalDictionarySettingsViewModel? = nil,
      availabilityProvider: (@MainActor () -> DictationAvailability)? = nil,
      readPermissionStatuses: (@MainActor () async -> DictationPermissionStatuses)? = nil,
      capsuleSleeper: @escaping @MainActor (Duration) async -> Void = { duration in
        try? await Task.sleep(for: duration, tolerance: .zero)
      },
      scheduleEscapeCancellation: @escaping @MainActor (
        @escaping @MainActor () async -> Void
      ) -> Void = { operation in
        _ = Task { @MainActor in await operation() }
      },
      startResourceMonitoring: @escaping @MainActor () -> Void = {},
      stopResourceMonitoring: @escaping @MainActor () -> Void = {},
      forceEnhancedInferenceCold: @escaping @MainActor () async -> Void = {},
      cleanupModelReady: @escaping @MainActor (AdmittedModelSettingsPresentation) -> Bool = {
        _ in false
      },
      localRoutingModelReady: @escaping @MainActor (
        AdmittedModelSettingsPresentation
      ) -> Bool = { _ in false },
      systemEvents: any DictationSystemEventObserving = SystemDictationEventObserver(),
      pendingDictations: PendingDictationQueue? = nil
    ) {
      self.appState = appState
      self.systemEvents = systemEvents
      self.pendingDictations = pendingDictations
      self.modelManager = modelManager
      self.historyController = historyController
      self.permissionController = permissionController
      self.editorRegistry = editorRegistry
      self.engineProvider = engineProvider
      self.coordinator = coordinator
      self.shortcutController = shortcutController
      let history = DictationUndoHistory(
        appState: appState,
        historyController: historyController,
        editorRegistry: editorRegistry,
        coordinator: coordinator,
        historyEnabled: { [weak appState] in
          appState?.preferences.dictationHistoryEnabled ?? true
        }
      )
      self.dictationHistory = history
      guard let escapeRegistrar = shortcutController.takeEscapeRegistrarForRuntime() else {
        preconditionFailure("DictationRuntime requires idle Escape registrar ownership")
      }
      self.escapeRegistrar = escapeRegistrar
      presentedCapsule = capsuleController
      let resolvedPersonalDictionaryStore = personalDictionaryStore
        ?? PersonalDictionaryStore(rootURL: AgentBridgeEndpoint.applicationSupportURL())
      self.personalDictionaryStore = resolvedPersonalDictionaryStore
      let learner = VocabularyEditLearner(
        store: resolvedPersonalDictionaryStore,
        isKnownWord: VocabularyEditLearner.systemWordList()
      )
      let learningMonitor = VocabularyLearningMonitor(learner: learner)
      appState.vocabularyLearning = learningMonitor
      let resolvedDictionarySettings = personalDictionarySettingsViewModel
        ?? PersonalDictionarySettingsViewModel(store: resolvedPersonalDictionaryStore)
      resolvedDictionarySettings.recordAliasChanges = { typed, removed, entry in
        try await learner.recordAliasChanges(
          typed: typed, removed: removed, entryID: entry.id, origin: entry.origin
        )
        learningMonitor.objectWillChange.send()
      }
      self.personalDictionarySettingsViewModel = resolvedDictionarySettings
      self.admittedModelSettingsViewModel = admittedModelSettingsViewModel
        ?? AdmittedModelSettingsViewModel(installer: makeAdmittedModelInstaller())
      self.cleanupAdmittedModelSettingsViewModel = cleanupAdmittedModelSettingsViewModel
      self.capsuleSleeper = capsuleSleeper
      self.scheduleEscapeCancellation = scheduleEscapeCancellation
      self.stopResourceMonitoring = stopResourceMonitoring
      self.forceEnhancedInferenceCold = forceEnhancedInferenceCold
      let settingsViewModel = self.admittedModelSettingsViewModel
      let resolvedAvailabilityProvider: @MainActor (
        AdmittedModelSettingsPresentation?, DictationPermissionStatuses?
      ) -> DictationAvailability
      self.readPermissionStatuses = readPermissionStatuses
        ?? (availabilityProvider == nil ? permissionController.readStatuses : nil)
      if let availabilityProvider {
        resolvedAvailabilityProvider = { _, _ in availabilityProvider() }
      } else {
        resolvedAvailabilityProvider = { cleanupPresentation, permissionStatuses in
          guard let cleanupPresentation else {
            return DictationAvailability.current(
              permissions: permissionController,
              enhancedModelReady: settingsViewModel.presentation.allowsEnhancedPreference,
              usesCleanupRules: true,
              permissionStatuses: permissionStatuses
            )
          }
          return DictationAvailability.current(
            permissions: permissionController,
            enhancedModelReady: settingsViewModel.presentation.allowsEnhancedPreference,
            cleanupModelReady: cleanupModelReady(cleanupPresentation),
            localRoutingModelReady: localRoutingModelReady(cleanupPresentation),
            permissionStatuses: permissionStatuses
          )
        }
      }
      self.availabilityProvider = resolvedAvailabilityProvider
      availability = resolvedAvailabilityProvider(
        self.cleanupAdmittedModelSettingsViewModel?.presentation, nil
      )
      phase = coordinator.phase
      modifierMonitorState = shortcutController.monitorState
      escapeRegistrar.eventHandler = { [weak self] in
        self?.receiveEscapeHotKey()
      }

      cleanupPresentationSubscription = cleanupAdmittedModelSettingsViewModel?
        .$presentation
      .sink { [weak self] presentation in
        self?.refreshAvailability(cleanupPresentation: presentation)
      }
      themeSnapshotSubscription = appState.$themeSnapshot.sink { [weak self] snapshot in
        self?.presentedCapsule?.updateTheme(snapshot)
      }

      coordinator.setEventObserver { [weak self] event in
        self?.receive(event)
      }
      pendingDictations?.onWaitingWorkChanged = { [weak self] isWaiting in
        self?.parkedWorkChanged(isWaiting: isWaiting)
      }
      if coordinator.canProvideInboxAdvice {
        coordinator.setInboxAdviceObserver { [weak self] in
          self?.synchronizeDictationRecovery()
        }
        observeInboxMenuTracking()
      }
      coordinator.setLevelObserver { [weak self] level in
        guard
          let self,
          self.appState?.preferences.dictationCapsuleEnabled == true
        else {
          return
        }
        switch self.phase {
        case .arming, .listening:
          self.presentedCapsule?.updateAudioLevel(level)
        case .idle, .finalizing, .cleaning, .routing, .saved, .failed:
          self.presentedCapsule?.updateAudioLevel(0)
        }
      }
      shortcutController.monitorStateHandler = { [weak self] state in
        guard let self else { return }
        modifierMonitorState = state
        if state == .running, isInputMonitoringNoticeDismissed {
          isInputMonitoringNoticeDismissed = false
        }
        refreshIdleShortcutAccessibility()
      }
      shortcutController.ownershipHandler = { [weak self] ownership in
        self?.receiveOwnership(ownership)
      }
      if let capsuleController { configureCapsuleInteraction(capsuleController) }
      FleckAppDelegate.unsavedDictation = { [weak self] in
        guard let self, self.coordinator.unfinishedCaptureID != nil,
          self.coordinator.replayingPendingDictationID == nil
        else { return nil }
        return { await self.saveDictationBeforeQuit() }
      }
      terminationObserver = ObserverToken(
        NotificationCenter.default.addObserver(
          forName: NSApplication.willTerminateNotification,
          object: nil,
          queue: .main
        ) { [weak self] _ in
          Task { @MainActor [weak self] in
            await self?.shutdown()
          }
        }
      )
      activationObserver = ObserverToken(
        NotificationCenter.default.addObserver(
          forName: NSApplication.didBecomeActiveNotification,
          object: nil,
          queue: .main
        ) { [weak self] _ in
          Task { @MainActor [weak self] in
            self?.applicationDidBecomeActive()
          }
        }
      )
      let assessment = startupAssessment
      startupAssessmentTask = Task { @MainActor [weak self] in
        await assessment()
        guard !Task.isCancelled else { return }
        self?.refreshAvailability()
        self?.synchronizePreferences()
        await self?.pendingDictations?.drain()
      }
      initialLoadSynchronizationTask = Task { @MainActor [weak self, weak appState] in
        await appState?.waitUntilInitialLoad()
        guard !Task.isCancelled, let self, let appState else { return }
        self.applyLoadedPreferences(appState.preferences)
        await self.pendingDictations?.drain()
      }
      synchronizePreferences()
      startResourceMonitoring()
      history.onFailure = { [weak self] message in
        self?.publishReceiptFailure(message)
      }
      coordinator.receiptHistory = history
      appState.dictationWillChange = { [weak history] noteID, body in
        history?.willChange(noteID: noteID, expectedBody: body)
      }
      appState.dictationDidCommit = { [weak history] receipt in
        history?.record(receipt)
      }
      appState.dictationWillInsert = { [weak history] captureID, noteIDs in
        history?.willInsert(captureID: captureID, noteIDs: noteIDs)
      }
      appState.dictationInsertionFailed = { [weak history] captureID in
        history?.insertionFailed(captureID: captureID)
      }
      coordinator.commitFocusedDictation = { [weak history] captureID, editor, text in
        history?.commitFocused(captureID: captureID, editor: editor, text: text)
      }
      coordinator.focusedDictationDidPersist = { [weak history] captureID in
        history?.focusedDidPersist(captureID: captureID)
      }
      coordinator.focusedDictationDidFail = { [weak history] captureID in
        history?.focusedDidFail(captureID: captureID)
      }
      dictationUndoKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) {
        [weak self] event in
        guard let self else { return event }
        let consumed = MainActor.assumeIsolated { self.consumesDictationUndoKeyEvent(event) }
        return consumed ? nil : event
      }
      systemEvents.start { [weak self] _ in
        Task { @MainActor [weak self] in
          await self?.finishUnownedCaptureAfterSystemInterruption()
        }
      }
    }

    private func finishUnownedCaptureAfterSystemInterruption() async {
      guard shortcutController.activeOwnership == nil,
        coordinator.replayingPendingDictationID == nil
      else { return }
      switch coordinator.phase {
      case .arming, .listening:
        await coordinator.finish()
      case .idle, .finalizing, .cleaning, .routing, .saved, .failed:
        return
      }
    }

    private func configureCapsuleInteraction(_ controller: DictationCapsuleController) {
      controller.configureInteraction(
        onPrimaryClick: { [weak self] in
          self?.capsulePrimaryClick()
        },
        onStop: { [weak self] in
          guard let self else { return }
          Task { @MainActor in
            await self.shortcutController.finishOwnedHandsFree()
          }
        },
        onCancel: { [weak self] in
          guard let self else { return }
          Task { @MainActor in
            await self.shortcutController.cancelOwnedSession()
          }
        },
        onOpenFleck: { [weak self] in
          self?.openFleckPanel()
        },
        onOpenHistory: { [weak self] in
          self?.openDictationHistory()
          self?.showIdleCapsule(ifOwnedBy: .dictation)
        },
        onOpenSettings: { [weak self] in
          self?.requestSettings(.dictation)
        },
        onDismiss: { [weak self] in
          self?.dismissVisibleCapsule()
        },
        onRecovery: { [weak self] in
          guard let self else { return }
          Task { @MainActor in
            await self.performRecoveryAction()
          }
        },
        onErrorRecovery: { [weak self] token in
          guard let self else { return }
          Task { @MainActor in
            await self.performErrorRecoveryAction(token)
          }
        }
      )
    }

    var isListening: Bool {
      if case .listening = phase { return true }
      return phase == .arming
    }

    var canCancel: Bool {
      switch phase {
      case .idle, .saved, .failed:
        false
      case .arming, .listening, .finalizing, .cleaning, .routing:
        true
      }
    }

    var microphoneSymbol: String {
      isListening ? "stop.circle.fill" : "mic"
    }

    var microphoneHelp: String {
      toolbarPresentation.primaryLabel
    }

    var toolbarPresentation: DictationToolbarPresentation {
      DictationToolbarPresentation(phase: phase)
    }

    var actualModifier: DictationModifierKey? {
      guard shortcutController.monitorState == .running else { return nil }
      return shortcutController.registeredModifier
    }

    var canChangeModifier: Bool {
      shortcutController.canChangeModifier
    }

    var modifierShortcutPresentation: DictationModifierSettingsPresentation {
      .init(
        selected: appState?.preferences.dictationModifierKey
          ?? desiredModifier
          ?? .rightOption,
        monitorStatus: modifierMonitorState,
        canChange: canChangeModifier
      )
    }

    var destinationGuidanceCopy: String {
      guard let lastCoordinatorEvent,
        let destination = Self.activeDestinationPresentation(for: lastCoordinatorEvent)
      else { return "Click in this note to dictate here." }
      return destination.guidance
    }

    private static func activeDestinationPresentation(
      for event: DictationCoordinatorEvent
    ) -> (guidance: String, compact: String)? {
      guard event.terminal == nil, let context = event.context else { return nil }
      switch context.mode {
      case .focused:
        guard let destination = context.destination else {
          return ("Dictating into this note", "This note")
        }
        return ("Dictating into \(destination.title)", destination.title)
      case .smartCapture:
        return ("Smart Capture", "Smart Capture")
      }
    }

    var recoveryCommand: DictationRecoveryCommandPresentation {
      .init(
        title: recoveryAction?.title ?? "Recover Last Dictation",
        isEnabled: recoveryAction != nil
          && !recoveryActionInFlight
          && coordinator.canConfigureShortcut
      )
    }

    func registerEditor(_ editor: any FocusedDictationEditing) {
      editorRegistry.register(editor)
      dictationHistory.editorDidMount(editor)
    }

    func unregisterEditor(_ editor: any FocusedDictationEditing) {
      dictationHistory.editorWillUnmount(editor)
      (editor as? EditorCommands)?.usesDictationReceiptHistory = false
      editorRegistry.unregister(editor)
    }

    func performUndoCommand(from editor: EditorCommands) {
      if dictationHistory.handleUndoCommand() { return }
      editor.undo()
    }

    func performRedoCommand(from editor: EditorCommands) {
      if dictationHistory.handleRedoCommand() { return }
      editor.redo()
    }

    private func consumesDictationUndoKeyEvent(_ event: NSEvent) -> Bool {
      guard event.type == .keyDown else { return false }
      let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
      let isUndo = modifiers == .command
      let isRedo = modifiers == [.command, .shift]
      guard isUndo || isRedo else { return false }
      guard event.charactersIgnoringModifiers?.lowercased() == "z" else { return false }
      if let window = event.window, window !== NSApp.keyWindow { return false }
      guard NSApp.keyWindow != nil else { return false }
      if isUndo {
        return dictationHistory.handleUndoCommand()
      }
      return dictationHistory.handleRedoCommand()
    }

    private func publishReceiptFailure(_ message: String) {
      captureFailure = .init(message: message, actions: [])
      if appState?.preferences.dictationCapsuleEnabled == true {
        showFailureCapsule(message, action: nil, failureKind: .generic)
      }
    }

    func toggle() async {
      guard !recoveryActionInFlight, !coordinator.recoveryOperationInFlight,
        coordinator.replayingPendingDictationID == nil
      else {
        return
      }
      switch coordinator.phase {
      case .idle, .saved, .failed:
        captureFailure = nil
        refreshAvailability()
        let preferredEngine = effectivePreferredEngine
        if preferredEngine == .standard,
           appState?.preferences.dictationSpeechEngine == .enhancedLocal {
          appState?.updatePreferences { $0.dictationSpeechEngine = .standard }
        }
        if preferredEngine == .standard, !availability.standardAvailable {
          let message =
            availability.standardFailureCopy
            ?? "Standard — Apple Speech is unavailable."
          publishPreflightFailure(
            message: message,
            actions: availability.openSystemSettings
          )
          return
        }
        #if CLEAN_DICTATION_ENHANCED_CANDIDATE
          captureEngine = preferredEngine
          captureReachedListening = false
        #endif
        let editor = editorRegistry.focusedEditor()
        let focusedEditor = editor?.canBeginFocusedDictation == true ? editor : nil
        await coordinator.start(
          mode: focusedEditor == nil ? .smartCapture : .focused,
          editor: focusedEditor,
          destination: focusedEditor == nil ? nil : selectedDestination()
        )
      case .arming, .listening:
        await coordinator.finish()
      case .finalizing, .cleaning, .routing:
        return
      }
    }

    func cancel() async {
      await coordinator.cancel()
    }

    private func capsulePrimaryClick() {
      guard let capsule = presentedCapsule else { return }
      switch capsule.currentContext.status {
      case .idle:
        _ = shortcutController.startPointerHandsFree()
      case .finalizing where parkedPillHeld && coordinator.canConfigureShortcut:
        _ = shortcutController.startPointerHandsFree()
      case .arming, .listening:
        guard capsule.currentContext.isHandsFree else { return }
        Task { @MainActor [weak self] in
          await self?.shortcutController.finishOwnedHandsFree()
        }
      case .failed, .saved, .savedWithoutCleanup, .noSpeech, .routingFailure, .repairingModel:
        dismissVisibleCapsule()
      case .finalizing, .cleaning, .routing, .saving:
        break
      }
    }

    private func dismissVisibleCapsule() {
      guard capsuleOwner != nil else { return }
      coordinator.discardRecognitionRetry()
      showIdleCapsule(ifOwnedBy: capsuleOwner)
    }

    func preferencesDidChange() {
      let current = appState?.preferences.dictationModifierKey
      if current != desiredModifier {
        desiredModifier = current
        needsModifierApplication = true
      }
      synchronizePreferences()
    }

    func changeModifier(to modifier: DictationModifierKey) async -> Bool {
      guard shortcutController.canChangeModifier else { return false }
      if !shortcutController.preflightAccess(), !shortcutController.requestAccess() {
        return false
      }
      do {
        try shortcutController.configure(modifier)
      } catch {
        return false
      }
      desiredModifier = modifier
      needsModifierApplication = false
      appState?.updatePreferences { $0.dictationModifierKey = modifier }
      refreshIdleShortcutAccessibility()
      return true
    }

    func retryModifierMonitoring() async -> Bool {
      guard let modifier = appState?.preferences.dictationModifierKey else {
        return false
      }
      return await changeModifier(to: modifier)
    }

    func recoverModifierMonitoring() async -> DictationSystemSettingsAction? {
      let enabled = await retryModifierMonitoring()
      guard !enabled else { return nil }
      guard modifierMonitorState == .unauthorized else { return nil }
      return .init(pane: .inputMonitoring)
    }

    func dismissInputMonitoringNotice() {
      guard modifierMonitorState == .unauthorized, !isInputMonitoringNoticeDismissed else { return }
      isInputMonitoringNoticeDismissed = true
    }

    func observeLocalModifierAttempt(_ modifier: DictationModifierKey) {
      guard isInputMonitoringNoticeDismissed, modifierMonitorState == .unauthorized,
        modifier == appState?.preferences.dictationModifierKey, canChangeModifier
      else { return }
      isInputMonitoringNoticeDismissed = false
    }

    func performModifierShortcutRecovery(
      openSettings: @escaping @MainActor (DictationSystemSettingsAction) -> Void
    ) async {
      guard canChangeModifier else { return }
      switch modifierShortcutPresentation.recoveryAction {
      case .enableInputMonitoring:
        guard let settings = await recoverModifierMonitoring() else { return }
        openSettings(settings)
      case .retry:
        _ = await retryModifierMonitoring()
      case nil:
        break
      }
    }

    func requestModifierMonitoringAccess() -> Bool {
      shortcutController.requestAccess()
    }

    var microphonePermissionStatus: DictationPermissionStatus {
      permissionController.currentMicrophoneStatus
    }

    var speechRecognitionPermissionStatus: DictationPermissionStatus {
      permissionController.currentSpeechStatus
    }

    func requestMicrophonePermission() async {
      _ = await permissionController.requestMicrophoneAccess()
      refreshAvailability()
    }

    func requestSpeechRecognitionPermission() async {
      _ = await permissionController.requestSpeechRecognitionAccess()
      refreshAvailability()
    }

    func requestInputMonitoringPermission() async -> Bool {
      await retryModifierMonitoring()
    }

    func setCapsulePresentedInline(_ isInline: Bool) {
      if presentedCapsule == nil {
        guard isInline else { return }
        objectWillChange.send()
      }
      capsuleController.setPresentedInline(isInline)
    }

    func applicationDidBecomeActive() {
      synchronizePreferences()
      guard let status = currentCapsuleStatus, case .failed = status,
        capsuleOwner == .dictation
      else { return }
      if let captureFailure, let presentedCapsule {
        let previous = presentedCapsule.currentContext
        if previous.sessionID == nil {
          if availability.standardAvailable {
            self.captureFailure = nil
            phase = coordinator.phase
            presentedCapsule.errorPresentationModel.clear()
            showIdleCapsule(ifOwnedBy: .dictation)
          } else {
            publishPreflightFailure(
              message: availability.standardFailureCopy ?? captureFailure.message,
              actions: availability.openSystemSettings
            )
          }
          return
        }
        self.captureFailure = .init(
          message: captureFailure.message,
          actions: availability.openSystemSettings
        )
        let context = DictationCapsuleContext(
          status: status,
          sessionID: previous.sessionID,
          trigger: previous.trigger,
          mode: previous.mode,
          isHandsFree: previous.isHandsFree,
          pipelineStage: previous.pipelineStage,
          cleanupOutcome: previous.cleanupOutcome,
          failureStage: previous.failureStage,
          failureProvenance: previous.failureProvenance,
          failureKind: capsuleFailureKind(for: previous)
        )
        showFailureCapsule(captureFailure.message, action: nil, context: context)
      } else if let event = lastCoordinatorEvent, event.terminal != nil {
        renderCoordinatorCapsule(event)
      }
    }

    func installOpenSettingsBridge(_ action: @escaping @MainActor () -> Void) {
      openSettingsBridge = action
      if pendingSettingsSection != nil {
        action()
      }
    }

    func installOpenNotesBridge(_ action: @escaping @MainActor () -> Void) {
      openNotesBridge = action
    }

    func requestSettings(_ section: SettingsSection) {
      pendingSettingsSection = section
      settingsRouteRevision &+= 1
      openSettingsBridge?()
    }

    func consumePendingSettingsSection() -> SettingsSection? {
      defer { pendingSettingsSection = nil }
      return pendingSettingsSection
    }

    func awaitStartupAssessment() async {
      await startupAssessmentTask?.value
      await initialLoadSynchronizationTask?.value
    }

    func waitForTerminalSynchronization() async {
      await terminalSynchronizationTask?.value
    }

    func capsuleReturnTaskForTesting() -> Task<Void, Never>? {
      capsuleReturnTask
    }

    func permissionRecoveryActions() -> [DictationSystemSettingsAction] {
      availability.openSystemSettings
    }

    func openSystemSettings(_ action: DictationSystemSettingsAction) {
#if DEBUG
      if let systemSettingsURLOpenerForTesting {
        _ = systemSettingsURLOpenerForTesting(action.url)
        return
      }
#endif
      NSWorkspace.shared.open(action.url)
    }

#if DEBUG
    private var systemSettingsURLOpenerForTesting: (@MainActor (URL) -> Bool)?

    func installSystemSettingsURLOpenerForTesting(
      _ opener: @escaping @MainActor (URL) -> Bool
    ) {
      systemSettingsURLOpenerForTesting = opener
    }
#endif

    func requestPermissionsAfterShortcutSetup() async {
      _ = await permissionController.requestAccess(
        for: effectivePreferredEngine,
        after: .shortcutSetupCompleted
      )
      refreshAvailability()
    }

    /// Returns once the capture is saved, or its audio is on disk for the next launch.
    func saveDictationBeforeQuit() async {
      guard let id = coordinator.unfinishedCaptureID else { return }
      pendingDictations?.requiresCheckpoint = true
      if !shortcutController.finishActiveDictation() {
        Task { await coordinator.finish() }
      }
      Task { await pendingDictations?.checkpointActiveRecording?() }
      // Note dictation is never replayed, so wait for its text; the audio on disk is the fallback.
      let audioIsEnough = !coordinator.isCapturingIntoNote
      while coordinator.unfinishedCaptureID == id,
        !(audioIsEnough && pendingDictations?.isSafeOnDisk(id) == true)
      {
        try? await Task.sleep(for: .milliseconds(20))
      }
    }

    func shutdown() async {
      if let shutdownTask {
        await shutdownTask.value
        return
      }
      shutdownCount += 1
      invalidateCapsuleReturn()
      tearDownEscapeRegistration()
      if let dictationUndoKeyMonitor {
        NSEvent.removeMonitor(dictationUndoKeyMonitor)
        self.dictationUndoKeyMonitor = nil
      }
      let startupAssessmentTask = startupAssessmentTask
      let initialLoadSynchronizationTask = initialLoadSynchronizationTask
      let terminalSynchronizationTask = terminalSynchronizationTask
      startupAssessmentTask?.cancel()
      initialLoadSynchronizationTask?.cancel()
      terminalSynchronizationTask?.cancel()
      cleanupPresentationSubscription?.cancel()
      cleanupPresentationSubscription = nil
      coordinator.setEventObserver(nil)
      pendingDictations?.stop()
      coordinator.setInboxAdviceObserver(nil)
      coordinator.setLevelObserver(nil)
      systemEvents.stop()
      if let terminationObserver {
        NotificationCenter.default.removeObserver(terminationObserver.value)
        self.terminationObserver = nil
      }
      if let activationObserver {
        NotificationCenter.default.removeObserver(activationObserver.value)
        self.activationObserver = nil
      }
      for observer in inboxMenuObservers {
        NotificationCenter.default.removeObserver(observer.value)
      }
      inboxMenuObservers.removeAll()
      trackingMenus.removeAll()
      coordinator.setInboxReviewPresented(false)
      replayWakePendingAfterInboxChoice = false
      let coordinator = coordinator
      let shortcutController = shortcutController
      let forceEnhancedInferenceCold = forceEnhancedInferenceCold
      stopResourceMonitoring()
      let task = Task { @MainActor [weak self] in
        await coordinator.cancelForShutdown()
        await coordinator.waitForTerminal()
        await shortcutController.uninstall()
        await startupAssessmentTask?.value
        await initialLoadSynchronizationTask?.value
        await terminalSynchronizationTask?.value
        await forceEnhancedInferenceCold()
        self?.dismissCapsule()
      }
      shutdownTask = task
      await task.value
    }

    private func synchronizePreferences(applyModifier: Bool = true, pollAvailability: Bool = true) {
      guard let appState else { return }
      coordinator.discardLocalCorrectionsIfHistoryDisabled()
      if pollAvailability {
        refreshAvailability()
      } else {
        objectWillChange.send()
      }
      if !CleanDictationFeatures.enhancedLocalCandidateEnabled,
        appState.preferences.dictationSpeechEngine != .standard
      {
        appState.updatePreferences { $0.dictationSpeechEngine = .standard }
      }
      if appState.preferences.dictationSpeechEngine == .enhancedLocal,
         !admittedModelSettingsViewModel.presentation.allowsEnhancedPreference {
        appState.updatePreferences { $0.dictationSpeechEngine = .standard }
      }

      guard appState.hasFinishedInitialLoad else { return }
      let currentDesiredModifier = appState.preferences.dictationModifierKey
      if desiredModifier != currentDesiredModifier {
        desiredModifier = currentDesiredModifier
        needsModifierApplication = true
      }
      if
        applyModifier,
        needsModifierApplication,
        shortcutController.canChangeModifier
      {
        let hasAccess = shortcutController.preflightAccess()
        if hasAccess {
          do {
            try shortcutController.configure(currentDesiredModifier)
            needsModifierApplication = false
          } catch {
          }
        }
      }

      synchronizeCapsulePreferences()
      refreshIdleShortcutAccessibility()
    }

    private func receive(_ event: DictationCoordinatorEvent) {
      #if DEBUG && CLEAN_DICTATION_ENHANCED_CANDIDATE
      let eventInstant = ContinuousClock.now
      defer {
        DebugDictationAudioReplay.active?.record(event, window: presentedCapsule?.panel.windowNumber, at: eventInstant)
      }
      #endif
      let isReplay = coordinator.replayingPendingDictationID.map { $0 == event.context?.sessionID } == true
      if isReplay, let id = event.context?.sessionID {
        guard event.terminal != nil else { return }
        if pendingDictations?.wasRecordedThisRun(id) == false {
          synchronizeDictationRecovery()
          synchronizeAfter(event)
          return
        }
      }
      #if DEBUG
      if let frameLog = FleckPillFrameLog.shared,
        lastCoordinatorEvent?.phase != event.phase
          || lastCoordinatorEvent?.context?.pipelineStage != event.context?.pipelineStage
          || (lastCoordinatorEvent?.terminal == nil) != (event.terminal == nil)
      {
        frameLog.mark(
          "coordinator \(String(String(describing: event.phase).prefix { $0 != "(" }))"
            + " stage=\(event.context.map { String(describing: $0.pipelineStage) } ?? "-")"
            + " terminal=\(event.terminal == nil ? 0 : 1)"
        )
      }
      #endif
      if !isReplay { updateEscapeRegistration(for: event) }
      lastCoordinatorEvent = event
      activeOwnership = shortcutController.activeOwnership
      if phase != event.phase { phase = event.phase }
      if case .saved(_, _, let destination?) = event.terminal {
        savedDestinations.send(destination)
      } else if case .saved(let destination) = event.phase {
        savedDestinations.send(destination)
      }
      synchronizeDictationRecovery()
      #if CLEAN_DICTATION_ENHANCED_CANDIDATE
        switch event.phase {
        case .arming:
          captureEngine =
            captureEngine
            ?? effectivePreferredEngine
          captureReachedListening = false
        case .listening(_, let engine):
          captureEngine = engine
          captureReachedListening = true
        case .idle, .finalizing, .cleaning, .routing, .saved, .failed:
          break
        }
      #endif
      updateCaptureFailure(for: event)
      #if CLEAN_DICTATION_ENHANCED_CANDIDATE
        if event.terminal != nil {
          captureEngine = nil
          captureReachedListening = false
        }
      #endif
      if keepsFinishingPillForParkedWork(after: event) {
        parkedPillHeld = true
      } else {
        presentCapsuleUpdate(.coordinator(event))
      }
      synchronizeAfter(event)
      drainPendingDictations(after: event)
    }

    private var parkedWorkShouldHoldPill: Bool {
      pendingDictations?.hasWaitingWork == true && coordinator.canConfigureShortcut
    }

    private func keepsFinishingPillForParkedWork(after event: DictationCoordinatorEvent) -> Bool {
      switch event.terminal {
      case .saved?, .cancelled?:
        break
      default:
        return false
      }
      return capsuleOwner == .dictation && currentCapsuleStatus == .finalizing
        && parkedWorkShouldHoldPill
    }

    private func parkedWorkChanged(isWaiting: Bool) {
      if isWaiting {
        guard capsuleOwner == nil || capsuleOwner == .idle, parkedWorkShouldHoldPill else { return }
        presentParkedProcessing()
      } else if parkedPillHeld {
        showIdleCapsule(ifOwnedBy: .dictation)
      }
    }

    private func presentParkedProcessing() {
      guard appState?.hasFinishedInitialLoad == true,
        appState?.preferences.dictationCapsuleEnabled == true
      else { return }
      if parkedPillHeld, capsuleOwner == .dictation, currentCapsuleStatus == .finalizing { return }
      let sessionID = UUID()
      let event = DictationCoordinatorEvent(
        phase: .finalizing,
        terminal: nil,
        context: DictationCoordinatorContext(
          sessionID: sessionID,
          mode: .smartCapture,
          pipelineStage: .capture,
          cleanupOutcome: nil,
          failureStage: nil
        )
      )
      showCapsule(
        Self.capsuleContext(for: event, ownership: nil),
        owner: .dictation,
        action: nil,
        coordinatorEvent: event
      )
      parkedPillHeld = true
    }

    private func drainPendingDictations(after event: DictationCoordinatorEvent) {
      guard event.terminal != nil, let pendingDictations, pendingDictations.hasPending,
        coordinator.replayingPendingDictationID == nil
      else { return }
      let shortcutController = shortcutController
      Task { @MainActor in
        await shortcutController.waitForTerminalObservation()
        await pendingDictations.drain()
      }
    }

    private func updateEscapeRegistration(for event: DictationCoordinatorEvent) {
      guard let sessionID = event.context?.sessionID else { return }
      if event.terminal != nil {
        guard escapeAttemptedSessionID == sessionID else { return }
        escapeAttemptedSessionID = nil
        escapeBoundSessionID = nil
        escapeCancellationRequestedSessionID = nil
        unregisterEscape()
        return
      }
      guard event.phase == .arming, escapeAttemptedSessionID != sessionID else { return }
      escapeAttemptedSessionID = sessionID
      escapeBoundSessionID = sessionID
      escapeCancellationRequestedSessionID = nil
      do {
        try escapeRegistrar.register(
          modifier: shortcutController.registeredModifier
            ?? appState?.preferences.dictationModifierKey
        )
      } catch {
        appState?.saveError =
          "Escape cancellation could not be enabled for this recording. Use Cancel Dictation."
      }
    }

    private func receiveEscapeHotKey() {
      guard
        let sessionID = escapeBoundSessionID,
        escapeCancellationRequestedSessionID != sessionID
      else { return }
      let shortcutSession: DictationShortcutSession?
      if let ownership = shortcutController.activeOwnership {
        guard
          ownership.session.id == sessionID,
          shortcutController.prepareRuntimeEscapeCancellation(ownership.session)
        else { return }
        shortcutSession = ownership.session
      } else {
        shortcutSession = nil
      }
      escapeCancellationRequestedSessionID = sessionID
      scheduleEscapeCancellation { [weak self] in
        guard
          let self,
          self.escapeBoundSessionID == sessionID,
          self.lastCoordinatorEvent?.terminal == nil,
          self.lastCoordinatorEvent?.context?.sessionID == sessionID
        else { return }
        if let shortcutSession {
          await self.shortcutController.deliverPreparedRuntimeEscapeCancellation(shortcutSession)
        } else {
          await self.coordinator.cancel()
        }
      }
    }

    @discardableResult
    private func unregisterEscape() -> Bool {
      do {
        try escapeRegistrar.unregister()
        return true
      } catch {
        appState?.saveError =
          "Escape cancellation could not be disabled. The shortcut may remain reserved until Fleck quits."
        return false
      }
    }

    private func tearDownEscapeRegistration() {
      escapeBoundSessionID = nil
      escapeAttemptedSessionID = nil
      escapeCancellationRequestedSessionID = nil
      escapeRegistrar.eventHandler = nil
      if !unregisterEscape() {
        unregisterEscape()
      }
    }

    private func receiveOwnership(_ ownership: DictationShortcutOwnership?) {
      activeOwnership = ownership
      guard let event = lastCoordinatorEvent else { return }
      guard event.terminal == nil else { return }
      guard ownership != nil else { return }
      presentCapsuleUpdate(.coordinator(event))
    }

    private var hasLiveCapturePresentation: Bool {
      switch phase {
      case .arming, .listening, .finalizing, .cleaning, .routing:
        true
      case .idle, .saved, .failed:
        false
      }
    }

    private func presentCapsuleUpdate(_ update: CapsuleUpdate) {
      guard appState?.hasFinishedInitialLoad == true else {
        preloadCapsuleUpdate = update
        return
      }
      renderCapsuleUpdate(update)
    }

    private func renderCapsuleUpdate(_ update: CapsuleUpdate) {
      guard appState?.preferences.dictationCapsuleEnabled == true else {
        dismissCapsule()
        return
      }
      switch update {
      case .preflightFailure(let message, let failureKind):
        showFailureCapsule(
          message,
          action: nil,
          failureKind: failureKind
        )
      case .coordinator(let event):
        renderCoordinatorCapsule(event)
      }
    }

    private func renderCoordinatorCapsule(_ event: DictationCoordinatorEvent) {
      if event.phase == .arming,
        let id = event.context?.sessionID,
        coordinator.isAwaitingModifierHold(id)
      { return }
      let eventContext = Self.capsuleContext(
        for: event,
        ownership: activeOwnership
      )
      let action = capsuleAction(for: coordinator.recoveryAction)
      let failureKind = capsuleFailureKind(for: eventContext)
      let destinationPresentation = Self.activeDestinationPresentation(for: event)
      let context = DictationCapsuleContext(
        status: eventContext.status,
        detailText: destinationPresentation?.guidance,
        compactDetailText: destinationPresentation?.compact,
        sessionID: eventContext.sessionID,
        trigger: eventContext.trigger,
        mode: eventContext.mode,
        isHandsFree: eventContext.isHandsFree,
        pipelineStage: eventContext.pipelineStage,
        cleanupOutcome: eventContext.cleanupOutcome,
        cleanupFallbackProvenance: eventContext.cleanupFallbackProvenance,
        failureStage: eventContext.failureStage,
        failureProvenance: eventContext.failureProvenance,
        failureKind: failureKind
      )
      if event.terminal == nil, case .saved = event.phase {
        showIdleCapsule(ifOwnedBy: .dictation)
        return
      }

      if let terminal = event.terminal {
        switch terminal {
        case .saved:
          showIdleCapsule(ifOwnedBy: .dictation)
        case .failed(let message):
          showFailureCapsule(
            message,
            action: action,
            context: context,
            coordinatorEvent: event
          )
        case .noSpeech:
          showCapsule(
            context,
            owner: .dictation,
            action: nil,
            coordinatorEvent: event
          )
          scheduleIdle(after: Self.failureCapsuleDuration, owner: .dictation)
        case .cancelled:
          showIdleCapsule()
        }
      } else {
        if case .failed(let message) = context.status {
          showFailureCapsule(message, action: action, context: context, coordinatorEvent: event)
        } else {
          showCapsule(context, owner: .dictation, action: action, coordinatorEvent: event)
        }
      }
    }

    private func capsuleFailureKind(
      for context: DictationCapsuleContext
    ) -> DictationCapsuleFailureKind? {
      guard case .failed(let message) = context.status else { return context.failureKind }
      if context.failureStage == .capture, coordinator.recoveryAction == .copy,
        capsuleErrorRecovery(for: context.sessionID).canCopyTranscript
      {
        return .save
      }
      if let typedKind = context.failureKind, typedKind != .generic {
        return typedKind
      }
      let resolved = DictationCapsuleFailureKind.resolve(
        message: message,
        failureStage: context.failureStage,
        permissionDenial: permissionDenialSource()
      )
      return resolved
    }

    private func permissionDenialSource() -> DictationPermissionDenialSource {
      if !availability.microphonePermission.permitsRequestOrUse { return .microphone }
      if !availability.speechPermission.permitsRequestOrUse { return .speechRecognition }
      return .ambiguous
    }

    private func publishPreflightFailure(
      message: String,
      actions: [DictationSystemSettingsAction]
    ) {
      phase = .failed(message)
      captureFailure = .init(message: message, actions: actions)
      let failureKind: DictationCapsuleFailureKind = if actions.contains(where: {
        $0.pane == .microphone
      }) {
        .microphoneAccess
      } else if actions.contains(where: { $0.pane == .speechRecognition }) {
        .speechRecognitionAccess
      } else {
        .speechUnavailable
      }
      presentCapsuleUpdate(.preflightFailure(message, failureKind))
    }

    private func showFailureCapsule(
      _ message: String,
      action: DictationCapsuleAction?,
      context: DictationCapsuleContext? = nil,
      failureKind: DictationCapsuleFailureKind? = nil,
      coordinatorEvent: DictationCoordinatorEvent? = nil
    ) {
      let context = context ?? DictationCapsuleContext(
        status: .failed(message),
        failureStage: nil,
        failureKind: failureKind
      )
      guard capsuleErrorRecovery(for: context.sessionID).showsVisibleError(
        FleckErrorKind.resolve(context: context, action: action),
        failureStage: context.failureStage
      ) else {
        closeFailureCapsule()
        return
      }
      showCapsule(
        context,
        owner: .dictation,
        action: action,
        coordinatorEvent: coordinatorEvent
      )
    }

    private func capsuleErrorRecovery(for sessionID: UUID?) -> DictationErrorRecoveryAvailability {
      DictationErrorRecoveryAvailability(
        recoveryAction: coordinator.recoveryAction,
        copyableTranscript: coordinator.copyableTranscript(forCapture: sessionID),
        hasRecordingInHistory: sessionID.map { historyController.temporaryRecoveryRecord?.id == $0 } ?? false
      )
    }

    private func closeFailureCapsule() {
      guard capsuleOwner == .dictation else { return }
      showIdleCapsule(ifOwnedBy: .dictation)
    }

    private func synchronizeAfter(_ event: DictationCoordinatorEvent) {
      guard event.terminal != nil else {
        synchronizePreferences()
        return
      }
      let pollAvailability = if case .saved? = event.terminal { false } else { true }
      synchronizePreferences(applyModifier: false, pollAvailability: pollAvailability)
      terminalSynchronizationTask?.cancel()
      let shortcutController = shortcutController
      terminalSynchronizationTask = Task { @MainActor [weak self] in
        await shortcutController.waitForTerminalObservation()
        guard !Task.isCancelled, let self else { return }
        if self.shortcutController.registeredModifier
          != self.appState?.preferences.dictationModifierKey
        {
          self.needsModifierApplication = true
        }
        self.synchronizePreferences(pollAvailability: pollAvailability)
        if !pollAvailability { await self.refreshAvailabilityAfterSave() }
      }
    }

    private func updateCaptureFailure(for event: DictationCoordinatorEvent) {
      switch event.phase {
      case .arming, .listening, .finalizing, .cleaning, .routing, .saved:
        captureFailure = nil
      case .idle:
        if event.terminal != nil { captureFailure = nil }
      case .failed(let message):
        let denied = DictationFailure.permissionDenied.localizedDescription
        let unavailable = DictationFailure.unavailable.localizedDescription
        refreshAvailability()
        #if CLEAN_DICTATION_ENHANCED_CANDIDATE
          switch captureEngine ?? .standard {
          case .standard:
            guard message == denied || message == unavailable else { return }
            captureFailure = .init(
              message: availability.standardFailureCopy ?? message,
              actions: availability.openSystemSettings
            )
          case .enhancedLocal:
            guard
              message == denied
                || message == unavailable
                || !captureReachedListening
            else { return }
            captureFailure = .init(
              message: availability.enhancedFailureCopy
                ?? "Enhanced Local could not start. Try again, repair the model in Dictation Settings, or switch to Standard.",
              actions: availability.openSystemSettings.filter {
                $0.pane == .microphone
              }
            )
          }
        #else
          guard message == denied || message == unavailable else { return }
          captureFailure = .init(
            message: availability.standardFailureCopy ?? message,
            actions: availability.openSystemSettings
          )
        #endif
      }
    }

    static func capsuleContext(
      for event: DictationCoordinatorEvent,
      ownership: DictationShortcutOwnership? = nil
    ) -> DictationCapsuleContext {
      let coordinatorContext = event.context
      let cleanupFallbackProvenance = coordinatorContext?.cleanupFallbackProvenance
      let terminalCleanup: DictationCleanupOutcome? = {
        guard case .saved(_, let cleanup, _) = event.terminal else { return nil }
        return cleanup
      }()
      let status: DictationCapsuleStatus
      if let terminal = event.terminal {
        switch terminal {
        case .saved(let mode, let cleanup, let destination):
          let title =
            mode == .focused
            ? "current note"
            : destination?.title ?? "your notes"
          status = cleanup == .cleaned || cleanupFallbackProvenance != .serviceFallback
            ? .saved(destination: title)
            : .savedWithoutCleanup(destination: title)
        case .failed(let message):
          status = .failed(message)
        case .noSpeech:
          status = .noSpeech
        case .cancelled:
          status = .idle
        }
      } else {
        if coordinatorContext?.pipelineStage == .save {
          status = .saving
        } else {
          switch event.phase {
          case .arming:
            status = .arming
          case .listening:
            status = .listening
          case .finalizing:
            status = .finalizing
          case .cleaning:
            status = .cleaning
          case .routing:
            status = .routing
          case .saved(let destination):
            status = .saved(destination: destination.title)
          case .failed(let message):
            status = .failed(message)
          case .idle:
            status = .idle
          }
        }
      }

      let failureMessage: String? = {
        if case .failed(let message) = status { return message }
        return nil
      }()
      return DictationCapsuleContext(
        status: status,
        sessionID: coordinatorContext?.sessionID ?? ownership?.session.id,
        trigger: ownership?.trigger,
        mode: coordinatorContext?.mode ?? ownership?.mode,
        isHandsFree: ownership?.isHandsFree ?? false,
        pipelineStage: coordinatorContext?.pipelineStage ?? Self.pipelineStage(for: event.phase),
        cleanupOutcome: {
          let cleanup = coordinatorContext?.cleanupOutcome ?? terminalCleanup
          return cleanup == .usedRaw && cleanupFallbackProvenance != .serviceFallback
            ? nil
            : cleanup
        }(),
        cleanupFallbackProvenance: cleanupFallbackProvenance,
        failureStage: coordinatorContext?.failureStage,
        failureProvenance: coordinatorContext?.failureProvenance,
        failureKind: failureMessage.flatMap {
          DictationCapsuleFailureKind.resolve(
            message: $0,
            failureStage: coordinatorContext?.failureStage
          )
        }
      )
    }

    static func capsuleStatus(for event: DictationCoordinatorEvent) -> DictationCapsuleStatus {
      capsuleContext(for: event).status
    }

    private static func pipelineStage(for phase: DictationPhase) -> DictationPipelineStage? {
      switch phase {
      case .arming, .listening, .finalizing:
        .capture
      case .cleaning:
        .polish
      case .routing:
        .organize
      case .saved:
        .save
      case .idle, .failed:
        nil
      }
    }

    private static func shortcutMessage(
      _ error: GlobalHoldShortcut.RegistrationError
    ) -> String {
      switch error {
      case .activeSession:
        "Finish the active dictation before changing its shortcut."
      case .eventDeliveryPending, .primaryKeyHeld:
        "Release the shortcut keys, then try again."
      case .monitorFailed, .system:
        "The modifier monitor could not be started."
      case .unauthorized:
        "Input Monitoring access is required for the modifier shortcut."
      case .uninstalled:
        "The shortcut controller is unavailable."
      }
    }

    private func applyLoadedPreferences(_ preferences: AppPreferences) {
      let bufferedCapsuleUpdate = preloadCapsuleUpdate
      preloadCapsuleUpdate = nil
      desiredModifier = preferences.dictationModifierKey
      needsModifierApplication = true
      appliedCapsuleEnabled = preferences.dictationCapsuleEnabled
      synchronizePreferences()
      guard preferences.dictationCapsuleEnabled else { return }
      if let bufferedCapsuleUpdate {
        renderCapsuleUpdate(bufferedCapsuleUpdate)
      } else {
        replayLiveCapsuleOrIdle()
      }
    }

    private func selectedDestination() -> DictationDestination? {
      appState?.selectedNote.map {
        DictationDestination(noteID: $0.id, title: $0.displayTitle)
      }
    }

    private func showCapsule(
      _ context: DictationCapsuleContext,
      owner: CapsuleOwner,
      action: DictationCapsuleAction? = nil,
      chooser: DictationCapsuleChooser? = nil,
      coordinatorEvent: DictationCoordinatorEvent? = nil,
      source: StaticString = #function
    ) {
      guard appState?.hasFinishedInitialLoad == true else { return }
      parkedPillHeld = false
      invalidateCapsuleReturn()
      capsuleOwner = owner
      let displayContext = context.presentationContext(with: chooser)
      currentCapsuleStatus = displayContext.status
      tracePillPresentation(displayContext.status, owner: owner, source: source)
      capsuleController.render(
        displayContext,
        action: action,
        chooser: chooser,
        coordinatorEvent: coordinatorEvent,
        onAction: { [weak self] in
          Task { @MainActor [weak self] in
            await self?.performRecoveryAction()
          }
        }
      )
    }

    private func showIdleCapsule(ifOwnedBy owner: CapsuleOwner? = nil, source: StaticString = #function) {
      guard owner == nil || capsuleOwner == owner else { return }
      guard appState?.hasFinishedInitialLoad == true else { return }
      guard appState?.preferences.dictationCapsuleEnabled == true else {
        dismissCapsule()
        return
      }
      if parkedWorkShouldHoldPill {
        presentParkedProcessing()
        return
      }
      parkedPillHeld = false
      invalidateCapsuleReturn()
      capsuleOwner = .idle
      currentCapsuleStatus = .idle
      tracePillPresentation(.idle, owner: .idle, source: source)
      capsuleController.presentIdle(
        dock: capsuleDock,
        accessibilityLabel: modifierShortcutPresentation.capsuleAccessibilityLabel,
        onOpenFleck: { [weak self] in self?.openFleckPanel() },
        onDockChanged: { [weak self] dock in self?.capsuleDockDidChange(dock) }
      )
    }

    private func tracePillPresentation(
      _ status: DictationCapsuleStatus, owner: CapsuleOwner, source: StaticString
    ) {
      guard Self.tracesPillTriggers else { return }
      let state = switch status {
      case .idle: "idle"
      case .arming: "arming"
      case .listening: "listening"
      case .finalizing: "finalizing"
      case .cleaning: "cleaning"
      case .routing: "routing"
      case .saving: "saving"
      case .saved, .savedWithoutCleanup: "saved"
      case .noSpeech: "noSpeech"
      case .repairingModel: "repairingModel"
      case .routingFailure, .failed: "failed"
      }
      let trigger = activeOwnership.map { String(describing: $0.trigger) } ?? "none"
      Self.pillLogger.debug(
        "pill show state=\(state, privacy: .public) owner=\(String(describing: owner), privacy: .public) trigger=\(trigger, privacy: .public) source=\(source.description, privacy: .public) replay=\(self.coordinator.replayingPendingDictationID != nil, privacy: .public)"
      )
    }

    private func refreshIdleShortcutAccessibility() {
      presentedCapsule?.updateIdleAccessibilityLabel(
        modifierShortcutPresentation.capsuleAccessibilityLabel
      )
    }

    #if DEBUG && CLEAN_DICTATION_ENHANCED_CANDIDATE
    func presentDebugReplayStandby() {
      showIdleCapsule()
    }
    #endif

    private func scheduleIdle(
      after delay: Duration,
      owner: CapsuleOwner
    ) {
      capsuleGeneration &+= 1
      let generation = capsuleGeneration
      capsuleReturnTask?.cancel()
      let sleeper = capsuleSleeper
      capsuleReturnTask = Task { @MainActor [weak self] in
        await sleeper(delay)
        guard
          !Task.isCancelled,
          let self,
          self.capsuleGeneration == generation,
          self.capsuleOwner == owner
        else { return }
        self.showIdleCapsule()
      }
    }

    private func invalidateCapsuleReturn() {
      capsuleGeneration &+= 1
      capsuleReturnTask?.cancel()
      capsuleReturnTask = nil
    }

    private func synchronizeCapsulePreferences() {
      guard let appState, appState.hasFinishedInitialLoad else { return }
      let enabled = appState.preferences.dictationCapsuleEnabled
      let dock = appState.preferences.dictationCapsuleDock
      let becameEnabled = appliedCapsuleEnabled != true && enabled
      let dockChanged = dock != capsuleDock
      capsuleDock = dock
      appliedCapsuleEnabled = enabled
      if dockChanged {
        presentedCapsule?.setDock(dock)
      }
      guard enabled else {
        preloadCapsuleUpdate = nil
        invalidateCapsuleReturn()
        dismissCapsule()
        return
      }
      if becameEnabled {
        replayLiveCapsuleOrIdle()
      }
    }

    private func replayLiveCapsuleOrIdle() {
      if hasLiveCapturePresentation {
        if let lastCoordinatorEvent, lastCoordinatorEvent.terminal == nil,
          lastCoordinatorEvent.phase == phase, lastCoordinatorEvent.context != nil
        {
          renderCoordinatorCapsule(lastCoordinatorEvent)
        } else if capsuleOwner != nil {
          dismissCapsule()
        }
        return
      }
      showIdleCapsule()
    }

    private func capsuleDockDidChange(_ dock: DictationCapsuleDock) {
      capsuleDock = dock
      appState?.updatePreferences { $0.dictationCapsuleDock = dock }
    }

    private func openFleckPanel() {
      NSApp.activate(ignoringOtherApps: true)
      NSApp.windows.first {
        $0 !== presentedCapsule?.panel && $0.title == "Fleck"
      }?.makeKeyAndOrderFront(nil)
    }

    private func capsuleAction(
      for action: DictationRecoveryAction?
    ) -> DictationCapsuleAction? {
      switch action {
      case .undo: .undo
      case .copy: .copy
      case .openHistory: .openHistory
      case .openDestination: .openDestination
      case nil: nil
      }
    }

    private func performErrorRecoveryAction(_ token: UInt64) async {
      guard let capsuleController = presentedCapsule else { return }
      let errorModel = capsuleController.errorPresentationModel
      guard let presentation = errorModel.presentation(forActionToken: token) else { return }
      switch presentation.kind {
      case .microphone:
        openSystemSettings(.init(pane: .microphone))
        errorModel.finishTransientAction(token)
      case .speechRecognition:
        openSystemSettings(.init(pane: .speechRecognition))
        errorModel.finishTransientAction(token)
      case .dictation, .speechUnavailable, .transcription, .interrupted, .noSpeech:
        guard capsuleOwner == .dictation, hasRetryableCapsuleError,
          capsuleController.currentContext.sessionID == presentation.sessionID
        else {
          errorModel.finishTransientAction(token)
          return
        }
        invalidateCapsuleReturn()
        await coordinator.waitForTerminal()
        await shortcutController.waitForTerminalObservation()
        guard !Task.isCancelled,
          errorModel.presentation(forActionToken: token) != nil,
          capsuleOwner == .dictation, hasRetryableCapsuleError,
          capsuleController.currentContext.sessionID == presentation.sessionID
        else {
          errorModel.finishTransientAction(token)
          return
        }
        if let captureID = presentation.sessionID,
          await coordinator.retryRecognition(captureID: captureID)
        {
          synchronizeDictationRecovery()
        } else {
          await toggle()
        }
        errorModel.finishTransientAction(token)
      case .insertion, .save:
        guard capsuleOwner == .dictation,
          case .some(.failed) = currentCapsuleStatus,
          capsuleController.currentContext.sessionID == presentation.sessionID,
          let text = capsuleErrorRecovery(for: presentation.sessionID).textForCopy
        else {
          errorModel.finishCopy(token, succeeded: false)
          return
        }
        if errorModel.finishCopy(token, succeeded: Self.writeCopyText(text)) {
          dismissVisibleCapsule()
        }
      case .usedOriginal, .repairing, .attention:
        errorModel.finishTransientAction(token)
      }
    }

    private var hasRetryableCapsuleError: Bool {
      switch currentCapsuleStatus {
      case .some(.noSpeech), .some(.failed): true
      default: false
      }
    }

    private func currentInboxDestinationChooser() -> DictationCapsuleChooser? {
      coordinator.inboxDestinationMenuSnapshot().map {
        DictationCapsuleChooser(
          ambiguity: $0.ambiguity,
          currentDestinationID: $0.currentDestinationID,
          allowsKeepInInbox: $0.currentDestinationID == $0.inboxID
        )
      }
    }

    private func synchronizeDictationRecovery() {
      let action = capsuleAction(for: coordinator.recoveryAction)
      if recoveryAction != action { recoveryAction = action }
      var chooser = currentInboxDestinationChooser()
      chooser?.reviewPresentationID = validInboxChooser?.reviewPresentationID
      if validInboxChooser != chooser {
        chooser?.reviewPresentationID = UUID()
        validInboxChooser = chooser
      }
      guard trackingMenus.isEmpty else { return }
      if inboxChooser != validInboxChooser { inboxChooser = validInboxChooser }
    }

    private func observeInboxMenuTracking() {
      inboxMenuObservers = [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification].map { name in
        ObserverToken(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
          [weak self] notification in
          guard let menu = notification.object as? NSMenu else { return }
          let identity = ObjectIdentifier(menu)
          MainActor.assumeIsolated {
            guard let self else { return }
            if name == NSMenu.didBeginTrackingNotification {
              self.trackingMenus.insert(identity)
              self.coordinator.setInboxReviewPresented(true)
            } else {
              self.trackingMenus.remove(identity)
              self.coordinator.setInboxReviewPresented(!self.trackingMenus.isEmpty)
              self.synchronizeDictationRecovery()
              self.wakeReplayAfterInboxChoiceIfReady()
            }
          }
        })
      }
    }

    func chooseInboxDestination(_ presentedChooser: DictationCapsuleChooser, noteID: UUID?) async {
      let captureID = presentedChooser.captureID
      guard let chooser = validInboxChooser, chooser.captureID == captureID,
        let presentationID = presentedChooser.reviewPresentationID,
        presentationID == chooser.reviewPresentationID,
        noteID.map({ id in chooser.choices.contains { $0.id == id } }) ?? chooser.allowsKeepInInbox
      else { return }
      let result = await coordinator.chooseDestination(
        captureID: captureID,
        noteID: noteID
      )
      synchronizeDictationRecovery()
      switch result {
      case .failed(_, let message)?:
        let freshChooser = currentInboxDestinationChooser()
        if let freshChooser, freshChooser.captureID == captureID, !freshChooser.allowsKeepInInbox {
          appState?.dictationHistoryRetryFailed(message, captureID: captureID)
          return
        }
        appState?.saveError = message
        if capsuleOwner == .dictation, case .routingFailure? = currentCapsuleStatus {
          showIdleCapsule(ifOwnedBy: .dictation)
        }
      case .completed?:
        appState?.dictationHistoryRetrySucceeded(captureID: captureID)
        if case .routingFailure? = currentCapsuleStatus,
          capsuleController.currentContext.sessionID == captureID
        {
          showIdleCapsule(ifOwnedBy: .dictation)
        }
        guard shutdownCount == 0 else { return }
        replayWakePendingAfterInboxChoice = pendingDictations?.hasPending == true
        wakeReplayAfterInboxChoiceIfReady()
      case nil:
        break
      }
    }

    private func wakeReplayAfterInboxChoiceIfReady() {
      guard shutdownCount == 0, replayWakePendingAfterInboxChoice, trackingMenus.isEmpty else { return }
      replayWakePendingAfterInboxChoice = false
      guard let pendingDictations, pendingDictations.hasPending else { return }
      Task { @MainActor [weak self] in
        guard self?.shutdownCount == 0 else { return }
        await pendingDictations.drain()
      }
    }

    func performRecoveryAction() async {
      guard recoveryCommand.isEnabled else { return }
      invalidateCapsuleReturn()
      recoveryActionInFlight = true
      recoveryAction = nil
      defer {
        recoveryActionInFlight = false
        synchronizeDictationRecovery()
        if let pendingDictations, pendingDictations.hasPending {
          Task { @MainActor in await pendingDictations.drain() }
        }
      }
      guard let result = await coordinator.performRecoveryAction() else { return }
      switch result {
      case .completed:
        showIdleCapsule(ifOwnedBy: .dictation)
      case .copy(let text):
        if Self.writeCopyText(text) {
          showIdleCapsule(ifOwnedBy: .dictation)
        }
      case .openHistory:
        openDictationHistory()
        showIdleCapsule(ifOwnedBy: .dictation)
      case .openDestination(let noteID):
        openDestination(noteID)
      }
    }

    private func openDestination(_ noteID: UUID) {
      guard appState?.workspace.notes.contains(where: { $0.id == noteID }) == true else {
        return
      }
      appState?.select(noteID)
      NSApp.activate(ignoringOtherApps: true)
      NSApp.windows.first {
        $0 !== presentedCapsule?.panel && $0.title == "Fleck"
      }?.makeKeyAndOrderFront(nil)
      showIdleCapsule(ifOwnedBy: .dictation)
    }

    func openHistoryDestination(_ noteID: UUID) {
      guard appState?.revealHistoryNote(noteID) == true else { return }
      openNotesBridge?()
      showIdleCapsule(ifOwnedBy: .dictation)
    }

    func openDictationHistory() {
      if let historyWindowController, historyWindowController.window?.isVisible == true {
        NSApp.activate(ignoringOtherApps: true)
        historyWindowController.showWindow(nil)
        historyWindowController.window?.makeKeyAndOrderFront(nil)
        return
      }
      let appearance = DictationHistoryWindowContent.Appearance(
        theme: appState?.themeSnapshot ?? .initial,
        preferences: appState?.preferences ?? AppPreferences()
      )
      let liveNoteIDs = appState.map { Set($0.workspace.notes.map(\.id)) }
      let appearanceUpdates = appState.map { state in
        state.$themeSnapshot
          .combineLatest(state.$preferences)
          .map { DictationHistoryWindowContent.Appearance(theme: $0.0, preferences: $0.1) }
          .removeDuplicates()
          .eraseToAnyPublisher()
      } ?? Just(appearance).eraseToAnyPublisher()
      let noteIDUpdates: AnyPublisher<Set<UUID>?, Never>
      if let state = appState {
        let membership = state.$workspace.map { (workspace: Workspace) in
          DictationHistoryWindowContent.NoteMembership(
            count: workspace.notes.count, firstID: workspace.notes.first?.id
          )
        }
        let workspaceChanges: AnyPublisher<Void, Never> = membership.removeDuplicates()
          .map { _ in () }.eraseToAnyPublisher()
        let trashChanges: AnyPublisher<Void, Never> = state.$trashedNotes
          .map { _ in () }.eraseToAnyPublisher()
        let changed = workspaceChanges.merge(with: trashChanges).receive(on: DispatchQueue.main)
        let ids = changed.map { [weak state] (_: Void) -> Set<UUID>? in
          guard let state else { return nil }
          return Set(state.workspace.notes.map(\.id))
        }
        noteIDUpdates = ids.removeDuplicates().eraseToAnyPublisher()
      } else {
        noteIDUpdates = Just(liveNoteIDs).eraseToAnyPublisher()
      }
      let view = DictationHistoryWindowContent(
        history: historyController,
        appearanceUpdates: appearanceUpdates,
        noteIDUpdates: noteIDUpdates,
        inboxChooserUpdates: $inboxChooser,
        onChooseInboxDestination: { [weak self] presentedChooser, noteID in
          Task { @MainActor in
            await self?.chooseInboxDestination(presentedChooser, noteID: noteID)
          }
        },
        onOpenDestination: { [weak self] noteID in
          self?.openHistoryDestination(noteID)
        },
        appearance: appearance,
        liveNoteIDs: liveNoteIDs
      )
      .focusEffectDisabled()
      let hostingController = NSHostingController(rootView: view)
      hostingController.safeAreaRegions = []
      let window = NSWindow(contentViewController: hostingController)
      window.title = "Dictation History"
      window.styleMask.insert(.fullSizeContentView)
      window.titleVisibility = .hidden
      window.titlebarAppearsTransparent = true
      window.toolbar = NSToolbar(identifier: "DictationHistory")
      window.toolbarStyle = .unified
      window.titlebarSeparatorStyle = .none
      window.isMovableByWindowBackground = true
      window.contentMinSize = NSSize(width: 680, height: 490)
      window.setContentSize(NSSize(width: 680, height: 640))
      let controller = NSWindowController(window: window)
      historyWindowController = controller
      NSApp.activate(ignoringOtherApps: true)
      controller.showWindow(nil)
      window.makeKeyAndOrderFront(nil)
    }

    private func dismissCapsule(ifOwnedBy owner: CapsuleOwner? = nil) {
      guard owner == nil || capsuleOwner == owner else { return }
      invalidateCapsuleReturn()
      currentCapsuleStatus = nil
      capsuleOwner = nil
      presentedCapsule?.dismiss()
    }

    private func refreshAvailability(
      cleanupPresentation: AdmittedModelSettingsPresentation? = nil,
      permissionStatuses: DictationPermissionStatuses? = nil
    ) {
      availabilityRevision &+= 1
      availability = availabilityProvider(
        cleanupPresentation ?? cleanupAdmittedModelSettingsViewModel?.presentation,
        permissionStatuses
      )
    }

    private func refreshAvailabilityAfterSave() async {
      let revision = availabilityRevision
      let statuses = await readPermissionStatuses?()
      guard !Task.isCancelled, revision == availabilityRevision else { return }
      refreshAvailability(permissionStatuses: statuses)
    }

    isolated deinit {
      let startupAssessmentTask = startupAssessmentTask
      let initialLoadSynchronizationTask = initialLoadSynchronizationTask
      let terminalSynchronizationTask = terminalSynchronizationTask
      capsuleReturnTask?.cancel()
      startupAssessmentTask?.cancel()
      initialLoadSynchronizationTask?.cancel()
      terminalSynchronizationTask?.cancel()
      cleanupPresentationSubscription?.cancel()
      if let terminationObserver {
        NotificationCenter.default.removeObserver(terminationObserver.value)
      }
      if let activationObserver {
        NotificationCenter.default.removeObserver(activationObserver.value)
      }
      for observer in inboxMenuObservers {
        NotificationCenter.default.removeObserver(observer.value)
      }
      guard shutdownCount == 0 else { return }
      let coordinator = coordinator
      let shortcutController = shortcutController
      let capsuleController = presentedCapsule
      let stopResourceMonitoring = stopResourceMonitoring
      let forceEnhancedInferenceCold = forceEnhancedInferenceCold
      let escapeRegistrar = escapeRegistrar
      let appState = appState
      stopResourceMonitoring()
      Task { @MainActor in
        escapeRegistrar.eventHandler = nil
        do {
          try escapeRegistrar.unregister()
        } catch {
          appState?.saveError =
            "Escape cancellation could not be disabled. The shortcut may remain reserved until Fleck quits."
        }
        await coordinator.cancel()
        await coordinator.waitForTerminal()
        await shortcutController.uninstall()
        await startupAssessmentTask?.value
        await initialLoadSynchronizationTask?.value
        await terminalSynchronizationTask?.value
        await forceEnhancedInferenceCold()
        capsuleController?.dismiss()
      }
    }

    private var effectivePreferredEngine: DictationSpeechEngine {
      Self.effectiveEngine(
        preference: appState?.preferences.dictationSpeechEngine,
        presentation: admittedModelSettingsViewModel.presentation
      )
    }

    static func effectiveEngine(
      preference _: DictationSpeechEngine?,
      presentation: AdmittedModelSettingsPresentation,
      enhancedRuntimeHealthy: Bool = true
    ) -> DictationSpeechEngine {
      #if CLEAN_DICTATION_ENHANCED_CANDIDATE
      guard presentation.allowsEnhancedPreference, enhancedRuntimeHealthy else {
        return .standard
      }
      return .enhancedLocal
      #else
      return .standard
      #endif
    }
  }

  @MainActor
  private final class DictationSpeechEngineProvider: SpeechEngineProviding {
    private let permissionController: DictationPermissionController
    private let microphoneUID: @MainActor () -> String?
    private let makeEnhancedCapture: @MainActor (UUID?) -> (any SpeechEngine)?

    init(
      permissionController: DictationPermissionController,
      microphoneUID: @escaping @MainActor () -> String?,
      makeEnhancedCapture: @escaping @MainActor (UUID?) -> (any SpeechEngine)? = { _ in nil }
    ) {
      self.permissionController = permissionController
      self.microphoneUID = microphoneUID
      self.makeEnhancedCapture = makeEnhancedCapture
    }

    func engineForCapture(preferred: DictationSpeechEngine) async throws -> any SpeechEngine {
      try await engineForCapture(preferred: preferred, captureID: nil)
    }

    func engineForCapture(
      preferred: DictationSpeechEngine,
      captureID: UUID?
    ) async throws -> any SpeechEngine {
      switch preferred {
      case .standard:
        #if DEBUG && CLEAN_DICTATION_ENHANCED_CANDIDATE
        if let replay = DebugDictationAudioReplay.active {
          return try replay.makeAppleEngine()
        }
        #endif
        return AppleSpeechCapture(
          microphoneUID: microphoneUID(),
          permissions: permissionController
        )
      case .enhancedLocal:
        #if CLEAN_DICTATION_ENHANCED_CANDIDATE
        guard let makeEnhancedCapture = makeEnhancedCapture(captureID) else {
          throw DictationFailure.unavailable
        }
        return makeEnhancedCapture
        #else
          throw DictationFailure.unavailable
        #endif
      }
    }
  }

  @MainActor
  final class DictationEditorRegistry {
    private final class WeakEditor {
      weak var value: (any FocusedDictationEditing)?

      init(_ value: any FocusedDictationEditing) {
        self.value = value
      }
    }

    private var editors: [WeakEditor] = []

    func register(_ editor: any FocusedDictationEditing) {
      editors.removeAll { $0.value == nil }
      guard !editors.contains(where: { $0.value === editor }) else { return }
      editors.append(WeakEditor(editor))
    }

    func unregister(_ editor: any FocusedDictationEditing) {
      editors.removeAll { $0.value == nil || $0.value === editor }
    }

    private func textViews(ofNote noteID: UUID) -> [NSTextView] {
      editors.compactMap { editor in
        guard let textView = (editor.value as? EditorCommands)?.textView,
          (textView.enclosingScrollView as? NativeEditorScrollView)?.noteID == noteID
        else { return nil }
        return textView
      }
    }

    func rewordsNextEdit(ofNote noteID: UUID) {
      for case let textView as ListAwareTextView in textViews(ofNote: noteID) {
        textView.rewordsNextExternalEdit = true
      }
    }

    func isInUse(_ range: NSRange, ofNote noteID: UUID) -> Bool {
      textViews(ofNote: noteID).contains { textView in
        return (textView.delegate as? NativeRichTextEditor.Coordinator)?.hasPendingLocalEdit == true
          || textView.isInUse(sourceRange: range)
      }
    }

    func focusedEditor() -> (any FocusedDictationEditing)? {
      editors.removeAll { $0.value == nil }
      return editors.compactMap(\.value).first { editor in
        guard let commands = editor as? EditorCommands, let textView = commands.textView else {
          return false
        }
        return textView.window?.isKeyWindow == true
          && textView.window?.firstResponder === textView
      }
    }

    func mountedNoteIDs() -> Set<UUID> {
      editors.removeAll { $0.value == nil }
      var noteIDs = Set<UUID>()
      for editor in editors.compactMap(\.value) {
        guard let commands = editor as? EditorCommands,
          let textView = commands.textView,
          let noteID = noteID(for: textView)
        else { continue }
        noteIDs.insert(noteID)
      }
      return noteIDs
    }

    func editor(forNote noteID: UUID) -> EditorCommands? {
      editors.removeAll { $0.value == nil }
      return editors.compactMap(\.value).compactMap { $0 as? EditorCommands }.first { commands in
        guard let textView = commands.textView else { return false }
        return self.noteID(for: textView) == noteID
      }
    }

    func textView(forNote noteID: UUID) -> ListAwareTextView? {
      editor(forNote: noteID)?.textView as? ListAwareTextView
    }

    func editor(in window: NSWindow) -> EditorCommands? {
      editors.removeAll { $0.value == nil }
      return editors.compactMap(\.value).compactMap { $0 as? EditorCommands }.first { commands in
        commands.textView?.window === window
      }
    }

    func noteID(for textView: NSTextView) -> UUID? {
      (textView.enclosingScrollView as? NativeEditorScrollView)?.noteID
    }

    func noteID(for editor: any FocusedDictationEditing) -> UUID? {
      guard let textView = (editor as? EditorCommands)?.textView else { return nil }
      return noteID(for: textView)
    }

    func isNotesWindow(_ window: NSWindow) -> Bool {
      editor(in: window) != nil || window.identifier?.rawValue == "pinned-notes"
    }
  }
  #endif

  extension NSTextView {
    /// The cursor is among or right after these words, a selection touches them, or text is being composed.
    func isInUse(sourceRange range: NSRange) -> Bool {
      guard !hasMarkedText() else { return true }
      let display = textStorage ?? NSTextStorage()
      return selectedRanges.contains { value in
        let selection = InlineNoteImageProjection.sourceRange(forDisplayRange: value.rangeValue, in: display)
        return selection.length == 0
          ? selection.location > range.location && selection.location <= NSMaxRange(range)
          : NSIntersectionRange(selection, range).length > 0
      }
    }
  }

  #if CLEAN_DICTATION_ENHANCED_CANDIDATE
    extension EnhancedModelVerifiedLoadState {
      var isReady: Bool {
        if case .ready = self { return true }
        return false
      }
    }
  #endif

  #if FLECK_APPLE_DICTATION_ONLY
    @MainActor
    final class SettingsNavigationRuntime: ObservableObject {
      @Published private(set) var settingsRouteRevision: UInt64 = 0
      private(set) var pendingSettingsSection: SettingsSection?
      private var openSettings: (@MainActor () -> Void)?

      func installOpenSettingsBridge(_ action: @escaping @MainActor () -> Void) {
        openSettings = action
        if pendingSettingsSection != nil { action() }
      }

      func requestSettings(_ section: SettingsSection) {
        guard SettingsSection.allCases.contains(section) else { return }
        pendingSettingsSection = section
        settingsRouteRevision &+= 1
        openSettings?()
      }

      func consumePendingSettingsSection() -> SettingsSection? {
        defer { pendingSettingsSection = nil }
        return pendingSettingsSection
      }
    }
  #else
    typealias SettingsNavigationRuntime = DictationRuntime
  #endif

  struct DictationSettingsEnvironmentBridge<Content: View>: View {
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.pinnedNotesSession) private var pinnedNotesSession
    @ObservedObject var runtime: SettingsNavigationRuntime
    let statusItemContextMenuController: StatusItemContextMenuController?
    let content: Content
    private let openSettingsAction: (@MainActor () -> Void)?

    init(
      runtime: SettingsNavigationRuntime,
      openSettingsAction: (@MainActor () -> Void)? = nil,
      statusItemContextMenuController: StatusItemContextMenuController? = nil,
      @ViewBuilder content: () -> Content
    ) {
      self.runtime = runtime
      self.openSettingsAction = openSettingsAction
      self.statusItemContextMenuController = statusItemContextMenuController
      self.content = content()
    }

    var body: some View {
      content
        .onAppear {
          let requestOpenSettings = openSettings
          let openPinnedWindow = openWindow
          let runtime = self.runtime
          let explicitOpenSettingsAction = openSettingsAction
          let showNotes: @MainActor () -> Void = { [pinnedNotesSession] in
            if pinnedNotesSession?.revealRestoredWindow() == true { return }
            NSApp.activate()
            openPinnedWindow(id: OnboardingWindowPresenter.windowIdentifier)
          }
          runtime.installOpenSettingsBridge {
            if let explicitOpenSettingsAction {
              explicitOpenSettingsAction()
            } else {
              requestOpenSettings()
            }
          }
          #if !FLECK_APPLE_DICTATION_ONLY
          runtime.installOpenNotesBridge(showNotes)
          #endif
          statusItemContextMenuController?.installActions(
            showNotes: showNotes,
            openSettings: { [runtime] in
              NSApp.activate()
              runtime.requestSettings(.editing)
            },
            openAbout: { [runtime] in
              NSApp.activate()
              runtime.requestSettings(.about)
            }
          )
        }
    }
  }

  private struct RestoredPinnedNotesTheme<Content: View>: View {
    @ObservedObject var appState: AppState
    @ViewBuilder let content: () -> Content

    var body: some View {
      content().fleckTheme(appState, snapshot: nil)
    }
  }

  struct FloatingWindowConfigurator: NSViewRepresentable {
    let isFloating: Bool

    func makeNSView(context: Context) -> WindowAttachmentView {
      WindowAttachmentView()
    }

    func updateNSView(_ view: WindowAttachmentView, context: Context) {
      let configure = { [weak view] in
        DispatchQueue.main.async {
          view?.window?.level = isFloating ? .floating : .normal
          view?.window?.hidesOnDeactivate = false
        }
      }
      view.onAttach = configure
      configure()
    }
  }
#else
  import Foundation

  @main
  enum FleckApp {
    static func main() {
      print("Fleck is a native macOS application. Build this package on macOS 14 or later.")
    }
  }
#endif
