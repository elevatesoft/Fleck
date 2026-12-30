#if os(macOS)
  import AppKit
  import FleckCore
  import SwiftUI
  import Testing

  @testable import FleckApp

  @Suite(.serialized) @MainActor
  struct OnboardingRenderingTests {
    @Test(
      .enabled(if: ProcessInfo.processInfo.environment["FLECK_ONBOARDING_RENDER_DIR"] != nil),
      arguments: [AppTheme.light, .dark]
    )
    func everyScreenRenders(_ appearance: AppTheme) async throws {
      let folder = URL(
        fileURLWithPath: try #require(
          ProcessInfo.processInfo.environment["FLECK_ONBOARDING_RENDER_DIR"]
        ), isDirectory: true
      )
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      if let resources = Bundle.main.resourceURL {
        let mark = resources.appendingPathComponent("fleck-mark.png")
        if !FileManager.default.fileExists(atPath: mark.path) {
          let assets = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Assets/fleck-mark.png")
          try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
          try FileManager.default.copyItem(at: assets, to: mark)
        }
      }
      let minimum = OnboardingWindowPresenter.minimumSize
      for size in [OnboardingWindowPresenter.defaultSize, minimum] {
        for step in OnboardingStep.allCases {
          let suffix = size == minimum ? "-minimum" : ""
          let name = "\(step.rawValue)-\(appearance.rawValue)\(suffix)"
          try await render(step, appearance: appearance, size: size, name: name, in: folder)
        }
      }
      let downloading = AdmittedModelInstallPhase.downloading(
        receivedBytes: 297_000_000, totalBytes: 464_413_247
      )
      let size = OnboardingWindowPresenter.defaultSize
      let mode = appearance.rawValue
      try await render(
        .models, appearance: appearance, size: size, speechPhase: .installed,
        name: "models-installed-\(mode)", in: folder
      )
      try await render(
        .models, appearance: appearance, size: size, speechPhase: downloading,
        name: "models-downloading-\(mode)", in: folder
      )
      try await render(
        .models, appearance: appearance, size: size,
        speechPhase: .failed(message: "The download stopped. Check your connection."),
        name: "models-failed-\(mode)", in: folder
      )
      try await render(
        .firstNote, appearance: appearance, size: size, isEmpty: true,
        name: "firstNote-empty-\(mode)", in: folder
      )
      try await render(
        .dictationAccess, appearance: appearance, size: size, access: .init(microphone: .denied),
        name: "dictationAccess-denied-\(mode)", in: folder
      )
      try await render(
        .finish, appearance: appearance, size: size, access: .init(),
        name: "finish-skipped-\(mode)", in: folder
      )
      try await render(
        .dictationTry, appearance: appearance, size: size, speechPhase: downloading,
        name: "dictationTry-downloading-\(mode)", in: folder
      )
      try await render(
        .dictationTry, appearance: appearance, size: size, dictation: .listening,
        name: "dictationTry-listening-\(mode)", in: folder
      )
      try await render(
        .dictationTry, appearance: appearance, size: size, dictation: .saved,
        name: "dictationTry-saved-\(mode)", in: folder
      )
    }

    @Test func onboardingFollowsTheLiveVoiceModelDownload() async throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("onboarding-live-\(UUID().uuidString)", isDirectory: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let state = AppState(store: LocalStore(rootURL: root))
      await state.waitUntilInitialLoad()
      state.updatePreferences {
        $0.onboardingProgress = .init(status: .inProgress(step: .models))
      }
      let voice = try fixtureVoiceModel()
      let runtime = try makeRuntime(
        state: state, root: root, modelCount: 1, speechPhase: .notInstalled, speech: voice.viewModel
      )
      let coordinator = OnboardingCoordinator(appState: state, dictationRuntime: runtime)
      var changes = 0
      let observation = coordinator.objectWillChange.sink { changes += 1 }
      defer { observation.cancel() }
      await coordinator.bootstrap()
      #expect(coordinator.visibleStep == .models)
      #expect(!coordinator.canContinue)

      for (phase, canContinue) in [
        (AdmittedModelInstallPhase.downloading(receivedBytes: 1, totalBytes: 10), true),
        (.failed(message: "Offline"), false), (.installed, true),
      ] {
        changes = 0
        voice.installer.send(phase)
        for _ in 0..<50 where voice.viewModel.presentation.phase != phase {
          try await Task.sleep(for: .milliseconds(10))
        }
        #expect(changes > 0)
        #expect(coordinator.canContinue == canContinue)
      }

      while coordinator.gateState == .required {
        if coordinator.visibleStep == .dictationAccess {
          await coordinator.skipCurrentStep()
        } else {
          await coordinator.continueFromCurrentStep()
        }
      }
      changes = 0
      voice.installer.send(.downloading(receivedBytes: 2, totalBytes: 10))
      for _ in 0..<50 where voice.viewModel.presentation.progress == nil {
        try await Task.sleep(for: .milliseconds(10))
      }
      #expect(voice.viewModel.presentation.progress != nil)
      #expect(changes == 0)
      await runtime.shutdown()
    }

    @Test func tryItContinuesAfterDictatingIntoTheOpenNote() async throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("onboarding-focused-\(UUID().uuidString)", isDirectory: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let state = AppState(store: LocalStore(rootURL: root))
      await state.waitUntilInitialLoad()
      state.updatePreferences {
        $0.onboardingProgress = .init(status: .inProgress(step: .dictationTry))
      }
      let provider = OnboardingEngineProvider()
      provider.engine = OnboardingSpeechEngine()
      let dictation = makeDictation(state: state, provider: provider)
      let runtime = try makeRuntime(
        state: state, root: root, modelCount: 1, speechPhase: .installed,
        provider: provider, dictation: dictation
      )
      let coordinator = OnboardingCoordinator(appState: state, dictationRuntime: runtime)
      await coordinator.bootstrap()
      #expect(coordinator.visibleStep == .dictationTry)
      #expect(!coordinator.canContinue)

      let note = try #require(state.selectedNote)
      await dictation.coordinator.start(
        mode: .focused, editor: OnboardingEditor(state: state),
        destination: .init(noteID: note.id, title: note.displayTitle)
      )
      await dictation.coordinator.finish()
      #expect(runtime.phase == .idle)
      #expect(state.selectedNote?.body == "Buy oat milk.")
      for _ in 0..<50 where !coordinator.canContinue {
        try await Task.sleep(for: .milliseconds(10))
      }
      #expect(coordinator.canContinue)
      #expect(coordinator.savedNoteID == note.id)
      #expect(coordinator.revealedNoteID == nil)
      await runtime.shutdown()
    }

    private enum Dictation {
      case waiting, listening, saved
    }

    private func render(
      _ step: OnboardingStep, appearance: AppTheme, size: NSSize, modelCount: Int = 1,
      speechPhase: AdmittedModelInstallPhase? = nil, dictation: Dictation = .waiting,
      access: OnboardingDictationAccess? = nil, isEmpty: Bool = false, name: String,
      in folder: URL
    ) async throws {
      let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("onboarding-render-\(UUID().uuidString)", isDirectory: true)
      defer { try? FileManager.default.removeItem(at: root) }
      let weekend = Note(
        title: "Weekend",
        body: "Farmers market on Saturday morning\n• Bring the tote bags\n• Ask about the sourdough"
      )
      let store = Note(
        title: "Inbox",
        body: "Pick up oat milk, eggs and coffee on the way home."
      )
      let showsStore = dictation == .saved || step == .finish
      var preferences = AppPreferences()
      preferences.theme = appearance
      preferences.dictationCapsuleEnabled = false
      preferences.onboardingProgress = .init(status: .inProgress(step: step))
      let localStore = LocalStore(rootURL: root)
      try await localStore.save(
        workspace: Workspace(
          notes: isEmpty ? [Note(title: "Untitled")] : showsStore ? [weekend, store] : [weekend],
          selectedNoteID: isEmpty ? nil : showsStore ? store.id : weekend.id,
          folders: [try Folder(name: "Work"), try Folder(name: "Personal")]
        ),
        preferences: preferences
      )
      let state = AppState(store: localStore)
      await state.waitUntilInitialLoad()
      let runtime = try makeRuntime(
        state: state, root: root, modelCount: modelCount,
        speechPhase: speechPhase ?? (step == .models ? .notInstalled : .installed)
      )
      let coordinator = OnboardingCoordinator(
        appState: state, dictationRuntime: runtime,
        dictationAccess: {
          access ?? (step == .dictationAccess ? .init(microphone: .authorized) : .allowed)
        }
      )
      await coordinator.bootstrap()
      #expect(coordinator.visibleStep == step)

      if dictation == .saved {
        coordinator.observeSavedDictation(.init(noteID: store.id, title: store.title))
      }

      let host = NSHostingView(rootView: FleckThemeTestRoot(state: state) {
        OnboardingFlowView(coordinator: coordinator, dictationRuntime: runtime)
          .focusEffectDisabled()
      })
      let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size),
        styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
        backing: .buffered, defer: false
      )
      window.isReleasedWhenClosed = false
      window.titlebarAppearsTransparent = true
      window.titleVisibility = .hidden
      host.sizingOptions = []
      window.contentView = host
      window.setContentSize(size)
      window.orderFrontRegardless()
      for _ in 0..<20 {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
      }
      if dictation == .listening, let model = runtime.presentedCapsule?.fleckPillModel {
        let session = UUID()
        model.presentListening(sessionID: session, at: 0, displayedEnergy: 0.8, reduceMotion: false)
        for frame in 1...60 {
          model.tick(at: Double(frame) / 60, displayedEnergy: 0.8)
          try await Task.sleep(for: .milliseconds(5))
        }
      }
      #expect(host.bounds.size == size)
      let image = try #require(
        CGWindowListCreateImage(
          .null, .optionIncludingWindow, CGWindowID(window.windowNumber),
          [.boundsIgnoreFraming, .nominalResolution]
        ))
      try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        .write(to: folder.appendingPathComponent("\(name).png"))
      window.contentView = nil
      window.close()
      await runtime.shutdown()
    }

    private func makeDictation(
      state: AppState, provider: OnboardingEngineProvider
    ) -> (coordinator: DictationCoordinator, history: DictationHistoryController) {
      let history = DictationHistoryController(
        load: { [] }, save: { _ in }, delete: { _ in }, clear: {}
      )
      let coordinator = DictationCoordinator(
        engineProvider: provider, preferredEngine: { .standard },
        cleaner: OnboardingCleaner(), router: OnboardingRouter(), saver: state,
        historyController: history, historyEnabled: { true }
      )
      return (coordinator, history)
    }

    private func makeRuntime(
      state: AppState, root: URL, modelCount: Int, speechPhase: AdmittedModelInstallPhase,
      speech: AdmittedModelSettingsViewModel? = nil,
      provider: OnboardingEngineProvider = OnboardingEngineProvider(),
      dictation: (coordinator: DictationCoordinator, history: DictationHistoryController)? = nil
    ) throws -> DictationRuntime {
      let (coordinator, history) = dictation ?? makeDictation(state: state, provider: provider)
      let models = try fixtureModelViewModels(speechPhase: speechPhase)
      let speech = speech ?? models.speech
      let availability = DictationAvailability.evaluate(.init(
        osMajorVersion: 26, architecture: .appleSilicon, microphonePermission: .authorized,
        speechPermission: .authorized, appleOnDeviceRecognitionSupported: true,
        enhancedModelReady: false, foundationModelAvailability: .unsupportedOS, usesCleanupRules: true
      ))
      return DictationRuntime(
        appState: state,
        modelManager: DictationModelCapability(),
        engineProvider: provider,
        coordinator: coordinator,
        shortcutController: GlobalHoldShortcut(
          handler: coordinator, monitor: ReadyNotesFixtureMonitor(),
          escapeRegistrar: OnboardingEscapeRegistrar()
        ),
        capsuleController: DictationCapsuleController(),
        historyController: history,
        permissionController: DictationPermissionController(
          microphoneStatus: { .authorized }, speechStatus: { .authorized },
          requestMicrophone: { true }, requestSpeech: { true }
        ),
        editorRegistry: DictationEditorRegistry(),
        startupAssessment: {},
        admittedModelSettingsViewModel: speech,
        cleanupAdmittedModelSettingsViewModel: modelCount > 1 ? models.cleanup : nil,
        availabilityProvider: { availability }
      )
    }
  }

  @MainActor
  private final class OnboardingEngineProvider: SpeechEngineProviding {
    var engine: (any SpeechEngine)?

    func engineForCapture(preferred _: DictationSpeechEngine) async throws -> any SpeechEngine {
      guard let engine else { throw DictationFailure.unavailable }
      return engine
    }
  }

  @MainActor
  private final class OnboardingSpeechEngine: SpeechEngine {
    let kind = DictationSpeechEngine.standard

    func start(
      provisional _: @escaping @MainActor @Sendable (String) -> Void,
      level _: @escaping @MainActor @Sendable (Float) -> Void
    ) async throws {}

    func finish() async throws -> String? { "Buy oat milk." }
    func cancel() async {}
    func releaseResources() async {}
  }

  @MainActor
  private final class OnboardingEditor: FocusedDictationEditing {
    let state: AppState
    let canBeginFocusedDictation = true

    init(state: AppState) { self.state = state }

    func beginFocusedDictation() -> Bool { true }
    func updateFocusedDictation(provisionalText _: String) {}
    func commitFocusedDictation(text: String) -> FocusedDictationCommitReceipt? {
      state.updateSelected(body: text)
      return FocusedDictationCommitReceipt()
    }
    func cancelFocusedDictation() {}
    func rollbackCommittedFocusedDictation(_: FocusedDictationCommitReceipt) -> Bool { true }
    func finalizeCommittedFocusedDictation(_: FocusedDictationCommitReceipt) {}
  }

  private struct OnboardingCleaner: TranscriptCleaning {
    func clean(_ rawTranscript: String) async throws -> String { rawTranscript }
  }

  private struct OnboardingRouter: DestinationRouting {
    func route(
      transcript _: String, candidates _: [DictationRoutingCandidate], inboxID _: UUID?
    ) async -> DictationRoutingDecision {
      .inbox
    }
  }

  @MainActor
  private final class OnboardingEscapeRegistrar: EscapeHotKeyRegistering {
    var eventHandler: (() -> Void)?
    func register() {}
    func unregister() {}
  }
#endif
