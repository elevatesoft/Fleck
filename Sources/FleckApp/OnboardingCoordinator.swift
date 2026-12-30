import Combine
import Foundation
import FleckCore

enum OnboardingBootstrapDecision: Equatable {
  case persistAndRequire(OnboardingProgress)
  case requireExisting
  case persistAndSkip(OnboardingProgress)
  case skipExisting
}

enum OnboardingBootstrapPolicy {
  static func resolve(
    source: LocalStoreSnapshotSource,
    progress: OnboardingProgress?
  ) -> OnboardingBootstrapDecision {
    guard let progress else {
      if source == .fresh {
        return .persistAndRequire(
          OnboardingProgress(status: .inProgress(step: .welcome))
        )
      }
      return .persistAndSkip(
        OnboardingProgress(status: .existingUserExempt)
      )
    }

    switch progress.status {
    case .inProgress:
      return .requireExisting
    case .completed, .existingUserExempt:
      return .skipExisting
    }
  }
}

enum OnboardingGateState: Equatable {
  case loading
  case required
  case complete
  case blocked(String)
}

#if !FLECK_APPLE_DICTATION_ONLY
struct OnboardingDictationAccess: Equatable {
  enum Permission: CaseIterable, Equatable {
    case microphone
    case speechRecognition
    case inputMonitoring
  }

  var microphone = DictationPermissionStatus.notDetermined
  var speechRecognition = DictationPermissionStatus.notDetermined
  var inputMonitoring = false

  func isAllowed(_ permission: Permission) -> Bool {
    switch permission {
    case .microphone: microphone == .authorized
    case .speechRecognition: speechRecognition == .authorized
    case .inputMonitoring: inputMonitoring
    }
  }

  var nextPermission: Permission? {
    Permission.allCases.first { !isAllowed($0) }
  }

  var isReady: Bool { nextPermission == nil }

  func needsSystemSettings(_ permission: Permission) -> Bool {
    switch permission {
    case .microphone: !microphone.permitsRequestOrUse
    case .speechRecognition: !speechRecognition.permitsRequestOrUse
    case .inputMonitoring: false
    }
  }
}

@MainActor
final class OnboardingCoordinator: ObservableObject {
  @Published private(set) var gateState: OnboardingGateState = .loading
  @Published private(set) var visibleStep: OnboardingStep = .welcome
  @Published private(set) var isSaving = false
  @Published private(set) var message: String?
  @Published private(set) var savedNoteID: UUID?
  @Published private(set) var revealedNoteID: UUID?

  private var isBootstrapping = false
  private var voiceModelChanges: AnyCancellable?
  private var dictationSaves: AnyCancellable?
  private let appState: AppState
  private weak var dictationRuntime: DictationRuntime?
  private let dictationAccessProvider: (@MainActor () -> OnboardingDictationAccess)?
  private let modelCountProvider: (@MainActor () -> Int)?
  private let voiceModelPhaseProvider: (@MainActor () -> AdmittedModelInstallPhase)?

  init(
    appState: AppState,
    dictationRuntime: DictationRuntime?,
    dictationAccess: (@MainActor () -> OnboardingDictationAccess)? = nil,
    modelCount: (@MainActor () -> Int)? = nil,
    voiceModelPhase: (@MainActor () -> AdmittedModelInstallPhase)? = nil
  ) {
    self.appState = appState
    self.dictationRuntime = dictationRuntime
    dictationAccessProvider = dictationAccess
    modelCountProvider = modelCount
    voiceModelPhaseProvider = voiceModelPhase
    voiceModelChanges = dictationRuntime?.admittedModelSettingsViewModel.objectWillChange
      .sink { [weak self] in
        guard let self, gateState == .required else { return }
        objectWillChange.send()
      }
    dictationSaves = dictationRuntime?.savedDestinations
      .sink { [weak self] destination in
        Task { @MainActor [weak self] in self?.observeSavedDictation(destination) }
      }
  }

  var persistedStep: OnboardingStep? {
    guard
      case .inProgress(let step) =
        appState.preferences.onboardingProgress?.status
    else { return nil }
    return step
  }

  var dictationAccess: OnboardingDictationAccess {
    if let dictationAccessProvider { return dictationAccessProvider() }
    guard let dictationRuntime else { return OnboardingDictationAccess() }
    return OnboardingDictationAccess(
      microphone: dictationRuntime.microphonePermissionStatus,
      speechRecognition: dictationRuntime.speechRecognitionPermissionStatus,
      inputMonitoring: dictationRuntime.modifierMonitorState == .running
    )
  }

  var modelCount: Int {
    if let modelCountProvider { return modelCountProvider() }
    guard let dictationRuntime else { return 0 }
    let entries = ModelLibraryCatalog.entries(
      speechViewModel: dictationRuntime.admittedModelSettingsViewModel,
      cleanupViewModel: dictationRuntime.cleanupAdmittedModelSettingsViewModel
    )
    return entries.contains { $0.descriptor.role == .asr } ? entries.count : 0
  }

  var voiceModelPhase: AdmittedModelInstallPhase {
    if let voiceModelPhaseProvider { return voiceModelPhaseProvider() }
    return dictationRuntime?.admittedModelSettingsViewModel.presentation.phase ?? .builtIn
  }

  private var hasStartedVoiceModel: Bool {
    switch voiceModelPhase {
    case .downloading, .verifying, .installing, .ready, .starting, .calibrating, .installed,
      .updateAvailable, .builtIn, .unsupported:
      true
    case .notInstalled, .repairRequired, .removing, .cancelled, .failed:
      false
    }
  }

  var hasWrittenFirstNote: Bool {
    appState.workspace.notes.contains { note in
      let title = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
      return !note.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        || note.richTextRTF != nil
        || !(title.isEmpty || title == "Untitled")
    }
  }

  var canContinue: Bool {
    switch visibleStep {
    case .firstNote: hasWrittenFirstNote
    case .models: hasStartedVoiceModel
    case .dictationAccess: dictationAccess.isReady
    case .dictationTry: savedNoteID != nil
    case .welcome, .dictationKey, .agents, .finish: true
    }
  }

  private var nextStep: OnboardingStep? {
    switch visibleStep {
    case .welcome: .firstNote
    case .firstNote: firstDictationStep
    case .models: .dictationAccess
    case .dictationAccess: .dictationKey
    case .dictationKey: .dictationTry
    case .dictationTry: .agents
    case .agents: .finish
    case .finish: nil
    }
  }

  private var skipStep: OnboardingStep? {
    switch visibleStep {
    case .models, .dictationAccess, .dictationKey, .dictationTry: .agents
    case .welcome, .firstNote, .agents, .finish: nil
    }
  }

  private var previousStep: OnboardingStep? {
    switch visibleStep {
    case .welcome, .finish: nil
    case .firstNote: .welcome
    case .models: .firstNote
    case .dictationAccess: modelCount > 0 ? .models : .firstNote
    case .dictationKey: .dictationAccess
    case .dictationTry: .dictationKey
    case .agents: lastDictationStep
    }
  }

  private var firstDictationStep: OnboardingStep {
    modelCount > 0 ? .models : .dictationAccess
  }

  private var lastDictationStep: OnboardingStep {
    if modelCount > 0, !hasStartedVoiceModel { return .models }
    return dictationAccess.isReady ? .dictationTry : .dictationAccess
  }

  func bootstrap() async {
    guard gateState == .loading, !isBootstrapping else { return }
    isBootstrapping = true
    defer { isBootstrapping = false }
    await appState.waitUntilInitialLoad()
    guard let source = appState.initialSnapshotSource else {
      gateState = .blocked(
        appState.saveError ?? "Fleck could not load the local notes workspace."
      )
      return
    }

    let decision = OnboardingBootstrapPolicy.resolve(
      source: source,
      progress: appState.preferences.onboardingProgress
    )
    do {
      switch decision {
      case .persistAndRequire(let progress):
        try await persist(progress)
        apply(progress)
        gateState = .required
      case .requireExisting:
        if let progress = appState.preferences.onboardingProgress {
          apply(progress)
        }
        gateState = .required
      case .persistAndSkip(let progress):
        try await persist(progress)
        gateState = .complete
      case .skipExisting:
        gateState = .complete
      }
    } catch {
      gateState = .blocked(error.localizedDescription)
    }
  }

  func continueFromCurrentStep() async {
    guard canContinue, !isSaving else { return }
    if let nextStep {
      await advance(to: nextStep)
    } else {
      await complete()
    }
  }

  func skipCurrentStep() async {
    guard let skipStep, !isSaving else { return }
    await advance(to: skipStep)
  }

  func goBack() {
    guard let previousStep else { return }
    visibleStep = previousStep
    message = nil
  }

  func allow(_ permission: OnboardingDictationAccess.Permission) async {
    guard let dictationRuntime else { return }
    let access = dictationAccess
    switch permission {
    case .microphone:
      if access.microphone == .notDetermined {
        await dictationRuntime.requestMicrophonePermission()
      } else {
        dictationRuntime.openSystemSettings(.init(pane: .microphone))
      }
    case .speechRecognition:
      if access.speechRecognition == .notDetermined {
        await dictationRuntime.requestSpeechRecognitionPermission()
      } else {
        dictationRuntime.openSystemSettings(.init(pane: .speechRecognition))
      }
    case .inputMonitoring:
      await dictationRuntime.performModifierShortcutRecovery { action in
        dictationRuntime.openSystemSettings(action)
      }
    }
    objectWillChange.send()
  }

  func selectModifier(_ modifier: DictationModifierKey) async {
    guard let dictationRuntime else {
      appState.updatePreferences { $0.dictationModifierKey = modifier }
      return
    }
    let isChanged = await dictationRuntime.changeModifier(to: modifier)
    message = isChanged ? nil : "Fleck couldn't change the key. Let go of it and try again."
  }

  func observeSavedDictation(_ destination: DictationDestination) {
    guard gateState == .required, visibleStep == .dictationTry,
      appState.workspace.notes.contains(where: { $0.id == destination.noteID })
    else { return }
    savedNoteID = destination.noteID
    guard appState.workspace.selectedNoteID != destination.noteID else { return }
    revealedNoteID = destination.noteID
    appState.select(destination.noteID)
  }

  private func advance(to step: OnboardingStep) async {
    do {
      try await persist(OnboardingProgress(status: .inProgress(step: step)))
      visibleStep = step
      message = nil
    } catch {
      message = error.localizedDescription
    }
  }

  private func complete() async {
    do {
      try await persist(OnboardingProgress(status: .completed))
      gateState = .complete
      message = nil
    } catch {
      message = error.localizedDescription
    }
  }

  private func persist(_ progress: OnboardingProgress) async throws {
    isSaving = true
    defer { isSaving = false }
    try await appState.persistOnboardingProgress(progress)
  }

  private func apply(_ progress: OnboardingProgress) {
    guard case .inProgress(let step) = progress.status else { return }
    visibleStep = step == .models && modelCount == 0 ? .dictationAccess : step
  }
}
#endif
