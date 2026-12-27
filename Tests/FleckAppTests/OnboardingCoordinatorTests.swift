import Foundation
import FleckCore
import Testing

@testable import FleckApp

@Test @MainActor func freshBootstrapPersistsWelcomeBeforeBecomingRequired() async {
  let fixture = await OnboardingCoordinatorFixture()

  await fixture.coordinator.bootstrap()

  #expect(
    fixture.state.preferences.onboardingProgress
      == OnboardingProgress(status: .inProgress(step: .welcome))
  )
  #expect(fixture.coordinator.gateState == .required)
  #expect(fixture.coordinator.visibleStep == .welcome)
}

@Test @MainActor func firstNoteRequiresARealMutation() async {
  let fixture = await OnboardingCoordinatorFixture()
  await fixture.coordinator.bootstrap()
  await fixture.coordinator.continueFromCurrentStep()

  #expect(fixture.coordinator.visibleStep == .firstNote)
  #expect(!fixture.coordinator.canContinue)
  await fixture.coordinator.continueFromCurrentStep()
  #expect(fixture.coordinator.visibleStep == .firstNote)

  fixture.state.updateSelected(body: "A real first thought")
  #expect(fixture.coordinator.canContinue)
}

@Test @MainActor func backIsTransientAndResumeStaysAtFurthestStep() async {
  let fixture = await OnboardingCoordinatorFixture()
  await fixture.reachDictationAccess()

  fixture.coordinator.goBack()

  #expect(fixture.coordinator.visibleStep == .models)
  #expect(fixture.coordinator.persistedStep == .dictationAccess)
}

@Test @MainActor func dictationContinuesOnlyOnceEveryPermissionIsAllowed() async {
  let fixture = await OnboardingCoordinatorFixture()
  await fixture.reachDictationAccess()
  fixture.access = .init(microphone: .authorized, speechRecognition: .authorized)
  #expect(fixture.coordinator.dictationAccess.nextPermission == .inputMonitoring)
  #expect(!fixture.coordinator.canContinue)

  fixture.access.inputMonitoring = true
  #expect(fixture.coordinator.canContinue)
  await fixture.coordinator.continueFromCurrentStep()
  #expect(fixture.coordinator.visibleStep == .dictationKey)
}

@Test @MainActor func dictationWaitsForTheVoiceModelDownload() async {
  let fixture = await OnboardingCoordinatorFixture()
  fixture.voiceModelPhase = .notInstalled
  await fixture.reachModels()
  #expect(!fixture.coordinator.canContinue)

  fixture.voiceModelPhase = .failed(message: "Offline")
  #expect(!fixture.coordinator.canContinue)

  fixture.voiceModelPhase = .downloading(receivedBytes: 1, totalBytes: 10)
  #expect(fixture.coordinator.canContinue)
  await fixture.coordinator.continueFromCurrentStep()
  #expect(fixture.coordinator.visibleStep == .dictationAccess)
  fixture.coordinator.goBack()
  #expect(fixture.coordinator.visibleStep == .models)
}

@Test func deniedPermissionsPointToSystemSettings() {
  let access = OnboardingDictationAccess(microphone: .denied)
  #expect(access.needsSystemSettings(.microphone))
  #expect(!access.needsSystemSettings(.speechRecognition))
  #expect(!access.needsSystemSettings(.inputMonitoring))
}

@Test @MainActor func skippingDictationLeavesItOutAndBackReturnsToIt() async {
  let fixture = await OnboardingCoordinatorFixture()
  fixture.voiceModelPhase = .notInstalled
  await fixture.reachModels()

  await fixture.coordinator.skipCurrentStep()
  #expect(fixture.coordinator.visibleStep == .agents)
  fixture.coordinator.goBack()
  #expect(fixture.coordinator.visibleStep == .models)
}

@Test @MainActor func buildsWithoutModelsGoStraightToPermissions() async {
  let fixture = await OnboardingCoordinatorFixture(modelCount: 0)
  await fixture.reachDictationAccess()
  fixture.coordinator.goBack()
  #expect(fixture.coordinator.visibleStep == .firstNote)
  await fixture.coordinator.continueFromCurrentStep()

  await fixture.coordinator.skipCurrentStep()
  #expect(fixture.coordinator.visibleStep == .agents)
  fixture.coordinator.goBack()
  #expect(fixture.coordinator.visibleStep == .dictationAccess)
}

@Test @MainActor func tryItContinuesOnlyOnceARealNoteWasSaved() async {
  let fixture = await OnboardingCoordinatorFixture()
  fixture.access = .allowed
  await fixture.reachDictationAccess()
  await fixture.coordinator.continueFromCurrentStep()
  await fixture.coordinator.continueFromCurrentStep()
  #expect(fixture.coordinator.visibleStep == .dictationTry)
  #expect(!fixture.coordinator.canContinue)

  fixture.coordinator.observeSavedDictation(.init(noteID: UUID(), title: "Missing"))
  #expect(!fixture.coordinator.canContinue)

  let noteID = fixture.state.addNote(inFolderID: nil)
  fixture.coordinator.observeSavedDictation(.init(noteID: noteID, title: "Store run"))
  #expect(fixture.coordinator.visibleStep == .dictationTry)
  #expect(fixture.coordinator.canContinue)
  #expect(fixture.state.workspace.selectedNoteID == noteID)

  await fixture.coordinator.continueFromCurrentStep()
  #expect(fixture.coordinator.visibleStep == .agents)
  fixture.coordinator.goBack()
  #expect(fixture.coordinator.visibleStep == .dictationTry)
}

@Test @MainActor func openFleckCompletesOnboarding() async {
  let fixture = await OnboardingCoordinatorFixture()
  await fixture.reachDictationAccess()
  await fixture.coordinator.skipCurrentStep()
  await fixture.coordinator.continueFromCurrentStep()
  #expect(fixture.coordinator.visibleStep == .finish)
  #expect(fixture.coordinator.gateState == .required)

  await fixture.coordinator.continueFromCurrentStep()

  #expect(fixture.coordinator.gateState == .complete)
  #expect(fixture.state.preferences.onboardingProgress?.status == .completed)
}

@MainActor
private final class OnboardingCoordinatorFixture {
  let root: URL
  let state: AppState
  var access = OnboardingDictationAccess()
  var voiceModelPhase = AdmittedModelInstallPhase.installed
  private(set) var coordinator: OnboardingCoordinator!

  init(modelCount: Int = 2) async {
    root = FileManager.default.temporaryDirectory
      .appendingPathComponent("onboarding-\(UUID().uuidString)", isDirectory: true)
    state = AppState(store: LocalStore(rootURL: root))
    await state.waitUntilInitialLoad()
    coordinator = OnboardingCoordinator(
      appState: state,
      dictationRuntime: nil,
      dictationAccess: { [unowned self] in access },
      modelCount: { modelCount },
      voiceModelPhase: { [unowned self] in voiceModelPhase }
    )
  }

  func reachModels() async {
    await coordinator.bootstrap()
    await coordinator.continueFromCurrentStep()
    state.updateSelected(body: "A real first thought")
    await coordinator.continueFromCurrentStep()
  }

  func reachDictationAccess() async {
    await reachModels()
    if coordinator.visibleStep == .models { await coordinator.continueFromCurrentStep() }
    #expect(coordinator.visibleStep == .dictationAccess)
  }

  deinit {
    try? FileManager.default.removeItem(at: root)
  }
}

extension OnboardingDictationAccess {
  static let allowed = Self(
    microphone: .authorized, speechRecognition: .authorized, inputMonitoring: true
  )
}
