#if os(macOS) && CLEAN_DICTATION_ENHANCED_CANDIDATE
import Combine
import Foundation

@MainActor
final class GemmaCleanupCandidateComposition {
  private enum LifecycleState: Equatable {
    case operational
    case mutationSuppressed
    case shutDown
  }

  typealias ActivationFactory = @MainActor (
    URL,
    @escaping @Sendable () async -> Void
  ) -> GemmaCleanupTestActivation.Result

  let modelManager: EnhancedModelManager
  let installer: any AdmittedModelInstalling
  let settingsViewModel: AdmittedModelSettingsViewModel
  let cleanupGenerator: DynamicCleanupGenerator
  let destinationRouter: DynamicDestinationRouter
  private let gate: GemmaCleanupLeaseGate
  private let verifiedLoadState: @MainActor () -> EnhancedModelVerifiedLoadState
  private let makeTransport: @Sendable (URL) -> any GemmaCleanupTransport
  private let foundationIsAvailable: @Sendable () -> Bool
  private let prepareForGeneration: @Sendable () async throws -> Void
  private var resident: (repository: URL, transport: WarmGemmaTransport)?
  private var requiresWarmHelper = false
  nonisolated static var canCoexistWithSpeech: Bool {
    ProcessInfo.processInfo.physicalMemory > 8 * 1_024 * 1_024 * 1_024
  }
  private var lifecycleState = LifecycleState.operational
  private var presentationSubscription: AnyCancellable?

  convenience init(
    applicationSupportURL: URL,
    pendingCleanupModelID: String? = nil,
    foundationIsAvailable: @escaping @Sendable () -> Bool,
    foundationGenerator: any BoundedCleanupGenerating,
    foundationRouter: any DestinationRouting,
    prepareForGeneration: @escaping @Sendable () async throws -> Void,
    verifiedLoadState: (@MainActor () -> EnhancedModelVerifiedLoadState)? = nil,
    makeActivation: ActivationFactory? = nil,
    leavesGemmaToNoteCleanup: Bool = true
  ) {
    let gate = GemmaCleanupLeaseGate()
    let mutationRelay = GemmaCleanupMutationRelay()
    let modelMutationWillBegin: @Sendable () async -> Void = {
      await mutationRelay.beginMutation()
    }
    let activation = makeActivation?(
      applicationSupportURL,
      modelMutationWillBegin
    ) ?? GemmaCleanupTestActivation.make(
      applicationSupportURL: applicationSupportURL,
      modelMutationWillBegin: modelMutationWillBegin,
      pendingCleanupModelID: pendingCleanupModelID
    )
    self.init(
      activation: activation,
      foundationIsAvailable: foundationIsAvailable,
      foundationGenerator: foundationGenerator,
      foundationRouter: foundationRouter,
      prepareForGeneration: prepareForGeneration,
      gate: gate,
      verifiedLoadState: verifiedLoadState,
      leavesGemmaToNoteCleanup: leavesGemmaToNoteCleanup
    )
    mutationRelay.composition = self
  }

  init(
    activation: GemmaCleanupTestActivation.Result,
    foundationIsAvailable: @escaping @Sendable () -> Bool,
    foundationGenerator: any BoundedCleanupGenerating,
    foundationRouter: any DestinationRouting,
    prepareForGeneration: @escaping @Sendable () async throws -> Void,
    gate: GemmaCleanupLeaseGate = GemmaCleanupLeaseGate(),
    verifiedLoadState: (@MainActor () -> EnhancedModelVerifiedLoadState)? = nil,
    leavesGemmaToNoteCleanup: Bool = true
  ) {
    let settingsViewModel = AdmittedModelSettingsViewModel(
      installer: activation.installer,
      context: .cleanup(fallbackLabel: "Faithful Local Fallback")
    )
    self.makeTransport = activation.makeTransport
    self.foundationIsAvailable = foundationIsAvailable
    self.prepareForGeneration = prepareForGeneration
    self.modelManager = activation.manager
    self.installer = activation.installer
    self.settingsViewModel = settingsViewModel
    self.gate = gate
    self.verifiedLoadState = verifiedLoadState ?? { [weak manager = activation.manager] in
      manager?.verifiedLoadState ?? .unavailable
    }
    cleanupGenerator = DynamicCleanupGenerator(
      foundationIsAvailable: foundationIsAvailable,
      foundationGenerator: foundationGenerator,
      gemmaGate: gate,
      leavesGemmaToNoteCleanup: leavesGemmaToNoteCleanup
    )
    destinationRouter = DynamicDestinationRouter(
      foundationIsAvailable: foundationIsAvailable,
      foundationRouter: foundationRouter,
      localRouter: GemmaDestinationRouter(generator: gate)
    )
    presentationSubscription = settingsViewModel.$presentation.sink { [weak self] presentation in
      self?.reconcileGate(presentation)
    }
    reconcileGate()
  }

  var inboxAdvisor: GemmaInboxRoutingAdvisor {
    let gate = gate
    return GemmaInboxRoutingAdvisor(generator: gate, advisoryRoute: gate)
  }

  func makeNoteCleaner() -> NoteCleaner {
    let gate = gate
    return NoteCleaner(
      generator: gate, readiness: { gate.readiness }, verifier: NoteCleaner.safestVerifier, startsColdHelper: true
    )
  }

  var isGemmaReady: Bool {
    isGemmaReady(for: settingsViewModel.presentation)
  }

  var isLocalRoutingReady: Bool {
    isLocalRoutingReady(for: settingsViewModel.presentation)
  }

  func isLocalRoutingReady(for presentation: AdmittedModelSettingsPresentation) -> Bool {
    isGemmaReady(for: presentation)
  }

  func isGemmaReady(for presentation: AdmittedModelSettingsPresentation) -> Bool {
    guard lifecycleState == .operational else { return false }
    guard presentation.phase == .installed else { return false }
    guard case .ready = verifiedLoadState() else { return false }
    return true
  }

  func reconcileGate() {
    reconcileGate(settingsViewModel.presentation)
  }

  func prewarmForCapture() {
    guard isGemmaReady, !foundationIsAvailable() else { return }
    resident?.transport.prewarm()
  }

  func systemPowerChanged(_ phase: DictationSystemPowerPhase) {
    switch phase {
    case .willSleep:
      resident?.transport.systemWillSleep()
    case .didWake:
      if isGemmaReady, !foundationIsAvailable() {
        resident?.transport.systemDidWake()
      } else {
        resident?.transport.systemWillSleep()
      }
    }
  }

  private func reconcileGate(_ presentation: AdmittedModelSettingsPresentation) {
    switch lifecycleState {
    case .shutDown:
      gate.disable()
      return
    case .mutationSuppressed:
      guard presentation.phase != .installed else {
        gate.disable()
        return
      }
      lifecycleState = .operational
      gate.disable()
      return
    case .operational:
      break
    }
    guard presentation.phase == .installed,
          case .ready(let repositoryURL) = verifiedLoadState() else {
      gate.disable()
      resident?.transport.unload()
      return
    }
    if resident?.repository != repositoryURL {
      resident?.transport.unload()
      resident = nil
      let launch = makeTransport(repositoryURL) as? GemmaCleanupProcessTransport
      requiresWarmHelper = launch != nil
      if Self.canCoexistWithSpeech, let launch {
        resident = (repositoryURL, WarmGemmaTransport(transport: launch))
      }
    }
    let transport = resident?.transport
    let requiresWarmHelper = requiresWarmHelper
    gate.enable(GemmaCleanupGenerator(
      transportFactory: { [makeTransport] in
        if let transport { return transport }
        return makeTransport(repositoryURL)
      },
      prepareForGeneration: prepareForGeneration,
      readiness: { !requiresWarmHelper || transport?.isReadyWithoutBlocking == true ? .ready : .cold }
    ))
  }

  func refresh() async {
    await settingsViewModel.refresh()
    reconcileGate()
  }

  func disable() {
    enterShutdown()
  }

  func shutdown() async {
    enterShutdown()
    installer.cancel()
    await gate.disableAndWait()
    await resident?.transport.shutdown()
    resident = nil
  }

  fileprivate func beginMutation() async {
    if lifecycleState != .shutDown {
      lifecycleState = .mutationSuppressed
    }
    await gate.disableAndWait()
    await resident?.transport.shutdown()
    resident = nil
  }

  private func enterShutdown() {
    lifecycleState = .shutDown
    presentationSubscription?.cancel()
    presentationSubscription = nil
    gate.disable()
    resident?.transport.unload()
  }

  isolated deinit {
    gate.disable()
    resident?.transport.unload()
  }
}

@MainActor
private final class GemmaCleanupMutationRelay {
  weak var composition: GemmaCleanupCandidateComposition?

  func beginMutation() async {
    await composition?.beginMutation()
  }
}
#endif
