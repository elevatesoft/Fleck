import Combine
import FleckCore
import Foundation
import os

enum DictationPhase: Equatable {
  case idle
  case arming
  case listening(mode: DictationMode, engine: DictationSpeechEngine)
  case finalizing
  case cleaning
  case routing
  case saved(DictationDestination)
  case failed(String)
}

enum DictationPipelineStage: Equatable, Sendable {
  case capture
  case polish
  case organize
  case save
}

enum DictationFailureProvenance: Equatable, Sendable {
  case insertion
  case persistence
}

struct DictationCoordinatorContext: Equatable, Sendable {
  let sessionID: UUID
  let mode: DictationMode
  let destination: DictationDestination?
  let pipelineStage: DictationPipelineStage
  let cleanupOutcome: DictationCleanupOutcome?
  let cleanupFallbackProvenance: DictationCleanupFallbackProvenance?
  let failureStage: DictationPipelineStage?
  let failureProvenance: DictationFailureProvenance?

  init(
    sessionID: UUID,
    mode: DictationMode,
    destination: DictationDestination? = nil,
    pipelineStage: DictationPipelineStage,
    cleanupOutcome: DictationCleanupOutcome?,
    cleanupFallbackProvenance: DictationCleanupFallbackProvenance? = nil,
    failureStage: DictationPipelineStage?,
    failureProvenance: DictationFailureProvenance? = nil
  ) {
    self.sessionID = sessionID
    self.mode = mode
    self.destination = destination
    self.pipelineStage = pipelineStage
    self.cleanupOutcome = cleanupOutcome
    self.cleanupFallbackProvenance = cleanupFallbackProvenance
    self.failureStage = failureStage
    self.failureProvenance = failureProvenance
  }
}

enum DictationTerminalOutcome: Equatable {
  case saved(
    mode: DictationMode,
    cleanup: DictationCleanupOutcome,
    destination: DictationDestination?
  )
  case noSpeech
  case failed(String)
  case cancelled
}

struct DictationCoordinatorEvent: Equatable {
  let phase: DictationPhase
  let terminal: DictationTerminalOutcome?
  let context: DictationCoordinatorContext?

  init(
    phase: DictationPhase,
    terminal: DictationTerminalOutcome?,
    context: DictationCoordinatorContext? = nil
  ) {
    self.phase = phase
    self.terminal = terminal
    self.context = context
  }
}

struct DictationShortcutSession: Equatable, Hashable, Sendable {
  let id: UUID
}

enum DictationRecoveryAction: Equatable {
  case undo
  case copy
  case openHistory
  case openDestination(UUID)
}

enum DictationRecoveryResult: Equatable {
  case completed
  case copy(String)
  case openHistory
  case openDestination(UUID)
}

enum DictationDestinationChoiceResult: Equatable {
  case completed
  case failed(status: String, message: String)
}

@MainActor
final class DictationCoordinator {
  typealias CaptureContextProvider = @MainActor (
    UUID, UInt64, DictationSpeechEngine
  ) async throws -> LocalWritingCaptureContext

  @MainActor
  private final class RoutingShortlist {
    var choices: [DictationRoutingChoice] = []
  }

  private struct PendingRoutingAmbiguity {
    var ambiguity: DictationRoutingAmbiguity
    var receipt: DictationInsertionReceipt
    var record: DictationHistoryRecord
    let inboxID: UUID
    let savesHistory: Bool
    let reviewText: String?
    /// The text filing saw, once the cleanup model has reworded the record.
    var filedTranscript: String?
    var advisory: InboxAdvice?
  }

  private struct InboxAdvice {
    let noteID: UUID
    let inboxRevision: UInt64
    let candidates: [DictationInboxAdviceCandidate]
  }

  private struct AutomaticAdviceMove {
    let captureID: UUID
    let inboxID: UUID
    let inboxDestination: DictationDestination
    let preMoveReceipt: DictationInsertionReceipt
    let preMoveRecord: DictationHistoryRecord
    let ambiguity: DictationRoutingAmbiguity
    let reviewText: String?
    let savesHistory: Bool
  }

  private struct PendingNoteClean {
    let captureID: UUID
    let receipt: DictationInsertionReceipt
    let rawText: String
    let startedAt: ContinuousClock.Instant
    let savesHistory: Bool
    let ownsPresentation: Bool
    var task: Task<Void, Never>?
    var isSwapping = false
    var supersededDuringSwap = false
    let afterwards: @MainActor (DictationInsertionReceipt) -> Void
  }

  private struct PreviousPresentation {
    let copyableTranscript: String?
    let copyableTranscriptCaptureID: UUID?
    let recoveryReceipt: DictationInsertionReceipt?
    let recoveryAction: DictationRecoveryAction?
    let pendingRoutingAmbiguity: PendingRoutingAmbiguity?
    let routingAmbiguity: DictationRoutingAmbiguity?
  }

  private struct PhysicalReleaseReceipt {
    let gesture: DictationPhysicalGesture
    let isShort: Bool
  }

  private enum CancellationOrigin {
    case user
    case shutdown
  }

  private struct Capture {
    let id: UUID
    let mode: DictationMode
    let selectedEngine: DictationSpeechEngine
    let contextGeneration: UInt64
    let editor: (any FocusedDictationEditing)?
    let destination: DictationDestination?
    let startedAt: Date
    var engine: (any SpeechEngine)?
    var processingSession: (any DictationProcessingSession)?
    var captureContext: LocalWritingCaptureContext?
    var captureContextTask: Task<LocalWritingCaptureContext, Error>?
    var startupTask: Task<Void, Never>?
    var processingUpdatesTask: Task<Void, Never>?
    var sourceFailureTask: Task<Void, Never>?
    var generation: UInt64 = 0
    var stablePrefix = ""
    var pipelineStage: DictationPipelineStage = .capture
    var cleanupOutcome: DictationCleanupOutcome?
    var cleanupFallbackProvenance: DictationCleanupFallbackProvenance? = nil
    var isStarting = true
    var isFinishing = false
    var isSourceFinishing = false
    var releaseRequested = false
    var holdAccepted = true
    var holdAuthorization: DictationHoldAuthorization?
    var audioReady = false
    var pendingAudioLevel: Float?
    var cancellationOrigin: CancellationOrigin?
    var cancelRequested: Bool { cancellationOrigin != nil }
    var routingTask: Task<DictationRoutingDecision, Never>?
    var processingSessionCancellationTask: Task<Void, Never>?
    var isTerminating = false
    var editorCancelled = false
    var focusedCommitReceipt: FocusedDictationCommitReceipt?
    var focusedPersistenceReceipt: FocusedDictationPersistenceReceipt?
    var focusedEditorRollbackSucceeded = false
    var focusedPersistenceCompensated = false
    var stopOrigin: DictationStopOrigin?
    var previousPresentation: PreviousPresentation?
    var physicalReleaseReceipt: PhysicalReleaseReceipt?
    var deferredStartupFailureMessage: String?
    var deferredStartupFailureTask: Task<Void, Never>?
    var deferredFinishTask: Task<Void, Never>?
  }

  private let engineProvider: any SpeechEngineProviding
  private let preferredEngine: @MainActor () -> DictationSpeechEngine
  private let cleaner: any TranscriptCleaning
  private let router: any DestinationRouting
  private let offersInboxReview: Bool
  /// Told the capture and its routed text when the user undoes a capture that was filed out of Inbox.
  var onFilingUndone: ((UUID, String) -> Void)?
  #if !FLECK_APPLE_DICTATION_ONLY
    weak var receiptHistory: DictationUndoHistory?
  #endif
  var commitFocusedDictation: @MainActor (UUID, any FocusedDictationEditing, String)
    -> FocusedDictationCommitReceipt? = { _, editor, text in
      editor.commitFocusedDictation(text: text)
    }
  var focusedDictationDidPersist: (@MainActor (UUID) -> Void)?
  var focusedDictationDidFail: (@MainActor (UUID) -> Void)?
  private var filedCapture: (id: UUID, text: String)?
  private let inboxAdvisor: (any DictationInboxAdvising)?
  private let inboxAdviceLexicalGuard = InboxAdviceLexicalGuard()
  private let routingBudget: Duration = .milliseconds(2_500)
  private let inboxAdviceBudget: Duration = .seconds(8)
  private let automaticInboxAdviceBudget: Duration = .seconds(5)
  var automaticallyMovesInboxAdvice = false
  var automaticallyMovesImplicitInboxAdvice = false
  private let saver: any DictationSaving
  private let historyController: DictationHistoryController
  private let historyEnabled: @MainActor () -> Bool
  private let localCorrections = DictationLocalCorrections()
  private var correctionHistoryObservation: AnyCancellable?
  private let processing: (any DictationProcessing)?
  private let captureContextProvider: CaptureContextProvider?
  private let clock: DictationClock
  private let holdThreshold: Duration
  private let holdSleeper: @Sendable (Duration) async -> Void

  private var capture: Capture?
  private var shortcutID: UUID?
  private var holdTask: Task<Void, Never>?
  private var activeShortcutSessions = Set<UUID>()
  private var shortcutTerminalWaiters: [UUID: [CheckedContinuation<Void, Never>]] = [:]
  private var terminalWaiters: [CheckedContinuation<Void, Never>] = []
  private var eventObserver: (@MainActor (DictationCoordinatorEvent) -> Void)?
  private var inboxAdviceObserver: (@MainActor () -> Void)?
  private var diagnosticObserver: (@MainActor (DictationDiagnosticObservation) -> Void)?
  private var levelObserver: (@MainActor (Float) -> Void)?
  private var pendingRecognitionRetry: (context: DictationCoordinatorContext, retry: DictationRecognitionRetry)?
  private var activeRecognitionRetry: Task<String?, Error>?
  private var pendingRoutingAmbiguity: PendingRoutingAmbiguity?
  private var inboxAdviceTask: Task<Void, Never>?
  private var inboxAdviceRevision: UInt64 = 0
  private var automaticAdviceMove: AutomaticAdviceMove?
  private var adviceMoveInFlight = false
  private var inboxReviewPresented = false
  private var noteCleaner: (any NoteCleaning)?
  private var noteCleanObserver: (@MainActor (NoteCleanOutcome) -> Void)?
  private var pendingNoteClean: PendingNoteClean? {
    didSet { if pendingNoteClean == nil { resumeNoteCleanWaiters() } }
  }
  private var noteCleanWaiters: [CheckedContinuation<Void, Never>] = []
  private var postSaveAdviceCaptures: Set<UUID> = []
  private var postSaveAdviceWaiters: [CheckedContinuation<Void, Never>] = []
  private var isShuttingDown = false
  private var noteCleanSwapInFlight = false
  var noteCleanTimeout: Duration = .seconds(15)
  private var nextCaptureContextGeneration: UInt64 = 1
  private var pendingDictations: PendingDictationQueue?
  private(set) var replayingPendingDictationID: UUID?
  private var replayCommitInFlight = false
  private var lastTerminalOutcome: (id: UUID, outcome: DictationTerminalOutcome)?
  private var replayAwaitingModel = false
  private var replayUnsavedCaptureID: UUID?

  private(set) var phase: DictationPhase = .idle
  private(set) var copyableTranscript: String?
  private var copyableTranscriptCaptureID: UUID?

  func copyableTranscript(forCapture id: UUID?) -> String? {
    guard let id, id == copyableTranscriptCaptureID else { return nil }
    return copyableTranscript
  }
  private(set) var recoveryReceipt: DictationInsertionReceipt?
  private(set) var recoveryAction: DictationRecoveryAction?
  private(set) var recoveryOperationInFlight = false
  private(set) var routingAmbiguity: DictationRoutingAmbiguity?
  private(set) var latestRuntimeMeasurements = DictationRuntimeMeasurements.empty
  private(set) var latestProcessingResult: DictationProcessingResult?
  private var latestMeasurementCaptureID: UUID?
  private var latestDiagnosticRevision: UInt64 = 0
  private var lastPublishedDiagnostics: DictationRuntimeMeasurements.Diagnostics?

  var canConfigureShortcut: Bool {
    capture == nil && shortcutID == nil && activeShortcutSessions.isEmpty
      && !recoveryOperationInFlight && !noteCleanSwapInFlight
  }

  var isReceiptSaveInFlight: Bool { noteCleanSwapInFlight || adviceMoveInFlight }

  var isNewCaptureActive: Bool {
    guard let capture else { return false }
    return !capture.isTerminating
  }

  var pendingNoteCleanCaptureID: UUID? { pendingNoteClean?.captureID }

  var canProvideInboxAdvice: Bool { inboxAdvisor != nil }

  var latestRuntimeDiagnostics: DictationRuntimeMeasurements.Diagnostics {
    var measurements = latestRuntimeMeasurements
    if let session = capture?.processingSession {
      measurements = measurements.overlaying(session.runtimeMeasurements)
    }
    if let engine = capture?.engine {
      measurements = measurements.overlaying(engine.runtimeMeasurements)
    }
    return measurements.diagnostics
  }

  init(
    engineProvider: any SpeechEngineProviding,
    preferredEngine: @escaping @MainActor () -> DictationSpeechEngine,
    cleaner: any TranscriptCleaning,
    router: any DestinationRouting,
    saver: any DictationSaving,
    historyStore: DictationHistoryStore,
    historyEnabled: @escaping @MainActor () -> Bool,
    processing: (any DictationProcessing)? = nil,
    captureContextProvider: CaptureContextProvider? = nil,
    inboxAdvisor: (any DictationInboxAdvising)? = nil,
    clock: DictationClock = .live,
    holdThreshold: Duration = .milliseconds(180),
    holdSleeper: @escaping @Sendable (Duration) async -> Void = { duration in
      try? await Task.sleep(for: duration)
    }
  ) {
    self.engineProvider = engineProvider
    self.preferredEngine = preferredEngine
    self.cleaner = cleaner
    self.router = router
    self.offersInboxReview = true
    self.inboxAdvisor = inboxAdvisor
    self.saver = saver
    historyController = DictationHistoryController(store: historyStore)
    self.historyEnabled = historyEnabled
    self.processing = processing
    self.captureContextProvider = captureContextProvider
    self.clock = clock
    self.holdThreshold = holdThreshold
    self.holdSleeper = holdSleeper
    observeCorrectionHistory()
  }

  init(
    engineProvider: any SpeechEngineProviding,
    preferredEngine: @escaping @MainActor () -> DictationSpeechEngine,
    cleaner: any TranscriptCleaning,
    router: any DestinationRouting,
    saver: any DictationSaving,
    historyController: DictationHistoryController,
    offersInboxReview: Bool = true,
    historyEnabled: @escaping @MainActor () -> Bool,
    processing: (any DictationProcessing)? = nil,
    captureContextProvider: CaptureContextProvider? = nil,
    inboxAdvisor: (any DictationInboxAdvising)? = nil,
    clock: DictationClock = .live,
    holdThreshold: Duration = .milliseconds(180),
    holdSleeper: @escaping @Sendable (Duration) async -> Void = { duration in
      try? await Task.sleep(for: duration)
    }
  ) {
    self.engineProvider = engineProvider
    self.preferredEngine = preferredEngine
    self.cleaner = cleaner
    self.router = router
    self.offersInboxReview = offersInboxReview
    self.inboxAdvisor = offersInboxReview ? inboxAdvisor : nil
    self.saver = saver
    self.historyController = historyController
    self.historyEnabled = historyEnabled
    self.processing = processing
    self.captureContextProvider = captureContextProvider
    self.clock = clock
    self.holdThreshold = holdThreshold
    self.holdSleeper = holdSleeper
    observeCorrectionHistory()
  }

  func setEventObserver(
    _ observer: (@MainActor (DictationCoordinatorEvent) -> Void)?
  ) {
    eventObserver = observer
  }

  func isAwaitingModifierHold(_ id: UUID) -> Bool {
    shortcutID == id && capture?.holdAccepted == false
  }

  func setNoteCleaner(_ cleaner: (any NoteCleaning)?) {
    noteCleaner = cleaner
  }

  func setNoteCleanObserver(_ observer: (@MainActor (NoteCleanOutcome) -> Void)?) {
    noteCleanObserver = observer
  }

  func setPendingDictationQueue(_ queue: PendingDictationQueue?) {
    pendingDictations = queue
  }

  func setInboxAdviceObserver(_ observer: (@MainActor () -> Void)?) {
    inboxAdviceObserver = observer
  }

  func setInboxReviewPresented(_ presented: Bool) {
    inboxReviewPresented = presented
  }

  func discardLocalCorrectionsIfHistoryDisabled() {
    if !historyEnabled() { localCorrections.removeAll() }
  }

  private func observeCorrectionHistory() {
    correctionHistoryObservation = historyController.$records.sink { [weak localCorrections] records in
      localCorrections?.purgeDeleted(from: records)
    }
  }

  func setDiagnosticObserver(
    _ observer: (@MainActor (DictationDiagnosticObservation) -> Void)?
  ) {
    diagnosticObserver = observer
  }

  func setLevelObserver(
    _ observer: (@MainActor (Float) -> Void)?
  ) {
    levelObserver = observer
  }

  @discardableResult
  func beginShortcut(
    editor: (any FocusedDictationEditing)?,
    destination: DictationDestination? = nil,
    physicalGesture: DictationPhysicalGesture = .absent
  ) -> DictationShortcutSession? {
    let session = DictationShortcutSession(id: UUID())
    return beginShortcut(
      session: session,
      editor: editor,
      destination: destination,
      physicalGesture: physicalGesture
    ) ? session : nil
  }

  @discardableResult
  func beginShortcut(
    session: DictationShortcutSession,
    editor: (any FocusedDictationEditing)?,
    destination: DictationDestination?,
    physicalGesture: DictationPhysicalGesture = .absent
  ) -> Bool {
    guard capture == nil, shortcutID == nil, !recoveryOperationInFlight,
      !activeShortcutSessions.contains(session.id)
    else {
      return false
    }
    let selectedEngine = preferredEngine()
    let contextGeneration = allocateCaptureContextGeneration()
    let focusedEditor = editor?.canBeginFocusedDictation == true ? editor : nil
    let previousPresentation = previousPresentationSnapshot()
    guard reserveCapture(
      id: session.id,
      mode: focusedEditor == nil ? .smartCapture : .focused,
      editor: focusedEditor,
      destination: focusedEditor == nil ? nil : destination,
      physicalGesture: physicalGesture,
      selectedEngine: selectedEngine,
      contextGeneration: contextGeneration,
      clearsPreviousPresentation: false,
      publishesArming: false
    ) else {
      return false
    }
    shortcutID = session.id
    let contextTask: Task<LocalWritingCaptureContext, Error>?
    if processing != nil, let captureContextProvider {
      contextTask = Task {
        try await captureContextProvider(session.id, contextGeneration, selectedEngine)
      }
    } else {
      contextTask = nil
    }
    if var active = capture, active.id == session.id {
      active.holdAccepted = false
      if processing?.preparesDictionaryDuringCapture == true {
        active.holdAuthorization = DictationHoldAuthorization()
      }
      active.captureContextTask = contextTask
      active.previousPresentation = previousPresentation
      capture = active
    }
    activeShortcutSessions.insert(session.id)
    setPhase(.arming)
    holdTask = Task { [weak self, holdSleeper, holdThreshold] in
      await holdSleeper(holdThreshold)
      guard !Task.isCancelled else { return }
      await self?.holdThresholdElapsed(session.id)
    }
    let startupTask = Task { @MainActor [weak self, contextTask] in
      guard let self else { return }
      await self.startShortcutCapture(session.id, contextTask: contextTask)
    }
    if var active = capture, active.id == session.id {
      active.startupTask = startupTask
      capture = active
    }
    return true
  }

  @discardableResult
  func beginHandsFreeShortcut(
    editor: (any FocusedDictationEditing)?,
    destination: DictationDestination? = nil,
    physicalGesture: DictationPhysicalGesture = .absent
  ) -> DictationShortcutSession? {
    let session = DictationShortcutSession(id: UUID())
    return beginHandsFreeShortcut(
      session: session,
      editor: editor,
      destination: destination,
      physicalGesture: physicalGesture
    ) ? session : nil
  }

  @discardableResult
  func beginHandsFreeShortcut(
    session: DictationShortcutSession,
    editor: (any FocusedDictationEditing)?,
    destination: DictationDestination?,
    physicalGesture: DictationPhysicalGesture = .absent
  ) -> Bool {
    guard capture == nil, shortcutID == nil, !recoveryOperationInFlight,
      !activeShortcutSessions.contains(session.id)
    else {
      return false
    }
    let focusedEditor = editor?.canBeginFocusedDictation == true ? editor : nil
    activeShortcutSessions.insert(session.id)
    guard reserveCapture(
      id: session.id,
      mode: focusedEditor == nil ? .smartCapture : .focused,
      editor: focusedEditor,
      destination: focusedEditor == nil ? nil : destination,
      physicalGesture: physicalGesture
    ) else {
      activeShortcutSessions.remove(session.id)
      return false
    }
    Task { [weak self] in
      await self?.startReservedCapture(session.id)
    }
    return true
  }

  func finishHandsFreeShortcut(
    _ session: DictationShortcutSession,
    stopOrigin: DictationStopOrigin
  ) async {
    guard activeShortcutSessions.contains(session.id), capture?.id == session.id else {
      return
    }
    if capture?.isStarting == true, !stopOrigin.isInterruption {
      await cancelActiveCapture(session.id)
      return
    }
    await finish(stopOrigin: stopOrigin)
  }

  func finishHandsFreeShortcut(_ session: DictationShortcutSession) async {
    await finishHandsFreeShortcut(
      session,
      stopOrigin: .toolbarAction(clock.now())
    )
  }

  func recordPhysicalRelease(
    _ session: DictationShortcutSession,
    physicalGesture: DictationPhysicalGesture
  ) {
    guard activeShortcutSessions.contains(session.id),
      var active = capture,
      active.id == session.id,
      active.previousPresentation != nil,
      active.physicalReleaseReceipt == nil,
      let pressedAt = physicalGesture.pressedAt,
      let releasedAt = physicalGesture.releasedAt
    else { return }
    let receipt = PhysicalReleaseReceipt(
      gesture: physicalGesture,
      isShort: pressedAt.duration(to: releasedAt) < holdThreshold
    )
    active.physicalReleaseReceipt = receipt
    active.holdAuthorization?.stopAudio()
    if !receipt.isShort, active.stopOrigin == nil {
      active.stopOrigin = .physicalRelease(releasedAt)
    }
    scheduleDeferredFinishIfReady(&active)
    capture = active
    guard receipt.isShort else {
      quietAudioFeedback(session.id)
      recordMeasurement(.physicalRelease, at: releasedAt, captureID: session.id)
      if active.deferredStartupFailureMessage != nil {
        acceptArmedShortcut(session.id)
      }
      return
    }

    requestCancellation(session.id, at: clock.now())
    holdTask?.cancel()
    if let previousPresentation = capture?.previousPresentation {
      restorePreviousPresentation(previousPresentation)
    }
  }

  func endShortcut(
    _ session: DictationShortcutSession,
    physicalGesture: DictationPhysicalGesture
  ) async {
    guard activeShortcutSessions.contains(session.id) else { return }
    let resolvedGesture = capture?.id == session.id
      ? capture?.physicalReleaseReceipt?.gesture ?? physicalGesture
      : physicalGesture
    if let pressedAt = resolvedGesture.pressedAt,
      let releasedAt = resolvedGesture.releasedAt,
      pressedAt.duration(to: releasedAt) < holdThreshold
    {
      if shortcutID == session.id {
        await cancelArmedShortcut(session.id)
      } else if capture?.id == session.id {
        if let previousPresentation = takePreviousPresentation(session.id) {
          restorePreviousPresentation(previousPresentation)
        }
        await cancelActiveCapture(session.id)
      }
      return
    }
    if shortcutID == session.id {
      guard let pressedAt = resolvedGesture.pressedAt,
        let releasedAt = resolvedGesture.releasedAt,
        pressedAt.duration(to: releasedAt) >= holdThreshold
      else {
        await cancelArmedShortcut(session.id)
        return
      }
      acceptArmedShortcut(session.id)
    }
    guard capture?.id == session.id else { return }
    if let releasedAt = resolvedGesture.releasedAt {
      capture?.holdAuthorization?.stopAudio()
      _ = takePreviousPresentation(session.id)
      recordMeasurement(.physicalRelease, at: releasedAt, captureID: session.id)
      await finish(stopOrigin: .physicalRelease(releasedAt))
    }
  }

  func endShortcut(_ session: DictationShortcutSession) async {
    guard activeShortcutSessions.contains(session.id) else { return }
    if shortcutID == session.id {
      await cancelArmedShortcut(session.id)
      return
    }
    guard capture?.id == session.id else { return }
    if capture?.isStarting == true {
      Task { [weak self] in
        await self?.cancelActiveCapture(session.id)
      }
      return
    }
    _ = takePreviousPresentation(session.id)
    await finish()
  }

  func cancelShortcut(_ session: DictationShortcutSession) async {
    guard activeShortcutSessions.contains(session.id) else { return }
    guard shortcutID == session.id || capture?.id == session.id else { return }
    await cancel()
  }

  func waitForShortcutTerminal(_ session: DictationShortcutSession) async {
    guard activeShortcutSessions.contains(session.id) else { return }
    await withCheckedContinuation { continuation in
      if activeShortcutSessions.contains(session.id) {
        shortcutTerminalWaiters[session.id, default: []].append(continuation)
      } else {
        continuation.resume()
      }
    }
  }

  func waitForTerminal() async {
    guard capture != nil || shortcutID != nil else { return }
    await withCheckedContinuation { continuation in
      if capture != nil || shortcutID != nil {
        terminalWaiters.append(continuation)
      } else {
        continuation.resume()
      }
    }
  }

  func start(
    mode: DictationMode,
    editor: (any FocusedDictationEditing)? = nil,
    destination: DictationDestination? = nil
  ) async {
    await startCapture(id: UUID(), mode: mode, editor: editor, destination: destination)
  }

  private func startCapture(
    id: UUID,
    mode: DictationMode,
    editor: (any FocusedDictationEditing)?,
    destination: DictationDestination?,
    physicalGesture: DictationPhysicalGesture = .absent,
    selectedEngine: DictationSpeechEngine? = nil,
    contextGeneration: UInt64? = nil,
    captureContext: LocalWritingCaptureContext? = nil
  ) async {
    guard reserveCapture(
      id: id,
      mode: mode,
      editor: editor,
      destination: destination,
      physicalGesture: physicalGesture,
      selectedEngine: selectedEngine,
      contextGeneration: contextGeneration,
      captureContext: captureContext
    ) else {
      return
    }
    await startReservedCapture(id)
  }

  private func reserveCapture(
    id: UUID,
    mode: DictationMode,
    editor: (any FocusedDictationEditing)?,
    destination: DictationDestination?,
    physicalGesture: DictationPhysicalGesture,
    selectedEngine fixedEngine: DictationSpeechEngine? = nil,
    contextGeneration fixedContextGeneration: UInt64? = nil,
    captureContext: LocalWritingCaptureContext? = nil,
    clearsPreviousPresentation: Bool = true,
    publishesArming: Bool = true
  ) -> Bool {
    guard capture == nil, shortcutID == nil, !recoveryOperationInFlight,
      historyController.temporaryRecoveryRecord == nil
    else {
      return false
    }
    let selectedEngine = fixedEngine ?? preferredEngine()
    if clearsPreviousPresentation {
      cancelInboxAdvice()
      clearPreviousPresentation()
    } else {
      cancelInboxAdvice()
    }
    latestMeasurementCaptureID = id
    latestRuntimeMeasurements = .empty
    latestDiagnosticRevision = 0
    lastPublishedDiagnostics = nil
    latestProcessingResult = nil
    recordMeasurement(.coordinatorEventReceived, at: clock.now(), captureID: id)
    if let pressedAt = physicalGesture.pressedAt {
      recordMeasurement(.physicalPress, at: pressedAt, captureID: id)
    }
    if let releasedAt = physicalGesture.releasedAt {
      recordMeasurement(.physicalRelease, at: releasedAt, captureID: id)
    }
    let focusedEditor = mode == .focused
      ? (editor?.canBeginFocusedDictation == true ? editor : nil)
      : nil
    let contextGeneration = fixedContextGeneration ?? allocateCaptureContextGeneration()
    capture = Capture(
      id: id,
      mode: mode,
      selectedEngine: selectedEngine,
      contextGeneration: contextGeneration,
      editor: focusedEditor,
      destination: mode == .focused ? destination : nil,
      startedAt: Date(),
      captureContext: captureContext
    )
    if publishesArming {
      if mode == .smartCapture { noteCleaner?.prewarm() }
      setPhase(.arming)
    }
    guard mode != .focused || (
      focusedEditor?.canBeginFocusedDictation == true && focusedEditor?.beginFocusedDictation() == true
    ) else {
      let outcome = DictationTerminalOutcome.failed("Unable to begin focused dictation.")
      let terminalContext = contextForCapture(
        capture!,
        failureStage: .capture
      )
      resolveMeasurements(
        outcome: outcome,
        diagnosticFailure: .processingFailure,
        failureStage: .capture,
        captureID: id
      )
      freezeMeasurements(captureID: id)
      capture = nil
      completeShortcutSession(id)
      publishTerminal(
        phase: .failed("Unable to begin focused dictation."),
        outcome: outcome,
        context: terminalContext
      )
      return false
    }
    return true
  }

  private func startShortcutCapture(
    _ id: UUID,
    contextTask: Task<LocalWritingCaptureContext, Error>?
  ) async {
    if let contextTask {
      do {
        let context = try await contextTask.value
        guard let current = capture, current.id == id else { return }
        guard context.captureID == id,
          context.generation == current.contextGeneration,
          context.speechEngine == current.selectedEngine
        else {
          throw StreamingDictationProcessorError.captureContextMismatch
        }
        guard await continueCapture(id) else { return }
        guard var active = capture, active.id == id else { return }
        active.captureContext = context
        capture = active
      } catch {
        await handleStartupFailure(id, error: error)
        return
      }
    }
    await startReservedCapture(id)
  }

  private func startReservedCapture(_ id: UUID) async {
    guard let reservedCapture = capture, reservedCapture.id == id else { return }
    let mode = reservedCapture.mode
    let selectedEngine = reservedCapture.selectedEngine
    if let processing {
      await startProcessingCapture(
        id,
        mode: mode,
        engine: selectedEngine,
        processing: processing
      )
      return
    }
    let engine: any SpeechEngine
    do {
      engine = try await engineProvider.engineForCapture(
        preferred: selectedEngine,
        captureID: id
      )
    } catch {
      await handleStartupFailure(id, error: error)
      return
    }
    guard var activeCapture = capture, activeCapture.id == id else {
      await release(engine)
      return
    }
    activeCapture.engine = engine
    activeCapture.isStarting = false
    capture = activeCapture
    guard await continueCapture(id) else { return }

    setStarting(id, true)
    do {
      try await engine.start(
        provisional: { [weak self] text in
          guard let self, self.isActive(id), self.capture?.holdAccepted == true,
            mode == .focused
          else { return }
          self.capture?.editor?.updateFocusedDictation(provisionalText: text)
        },
        level: { [weak self] level in
          self?.observeAudioReadiness(id, level: level)
        },
        failure: { [weak self] error in
          self?.scheduleSourceFailure(id, error: error)
        }
      )
    } catch {
      overlay(engine.runtimeMeasurements, captureID: id)
      await handleStartupFailure(id, error: error)
      return
    }
    overlay(engine.runtimeMeasurements, captureID: id)
    guard finishStarting(id) != nil else { return }
    guard await continueCapture(id) else { return }
    observeAudioReadiness(id)
    guard let current = capture, current.id == id else { return }
    if current.releaseRequested, let stopOrigin = current.stopOrigin {
      await finish(stopOrigin: stopOrigin)
    }
  }

  private func startProcessingCapture(
    _ id: UUID,
    mode: DictationMode,
    engine: DictationSpeechEngine,
    processing: any DictationProcessing
  ) async {
    if capture?.captureContext == nil, captureContextProvider == nil,
      !processing.preparesDictionaryDuringCapture
    {
      await handleStartupFailure(id, error: StreamingDictationProcessorError.captureContextMismatch)
      return
    }
    if capture?.captureContext == nil, let captureContextProvider {
      let context: LocalWritingCaptureContext
      do {
        guard let reserved = capture, reserved.id == id else { return }
        context = try await captureContextProvider(
          id,
          reserved.contextGeneration,
          engine
        )
        guard context.captureID == id,
          context.generation == reserved.contextGeneration,
          context.speechEngine == engine
        else {
          throw StreamingDictationProcessorError.captureContextMismatch
        }
      } catch {
        await handleStartupFailure(id, error: error)
        return
      }
      guard await continueCapture(id) else { return }
      guard var active = capture, active.id == id else { return }
      active.captureContext = context
      capture = active
    }

    await processing.prepare(for: .immediateCapture)
    guard await continueCapture(id) else { return }

    let session: any DictationProcessingSession
    do {
      guard let reserved = capture, reserved.id == id else { return }
      let configuration = if let context = reserved.captureContext {
        DictationProcessingConfiguration(mode: mode, captureContext: context)
      } else {
        DictationProcessingConfiguration(
          captureID: id,
          mode: mode,
          recognitionContext: .englishDefault,
          engine: engine,
          captureGeneration: reserved.contextGeneration,
          holdAuthorization: reserved.holdAuthorization
        )
      }
      session = try await processing.begin(
        configuration: configuration,
        level: { [weak self] level in
          self?.observeAudioReadiness(id, level: level)
        },
        startAuthorized: { [weak self] in
          self?.isStartAuthorized(id) == true
        }
      )
    } catch {
      overlay(processing.runtimeMeasurements(for: id), captureID: id)
      if let failure = startupFailure(for: error) {
        recordFailureIfMissing(failure, captureID: id)
      }
      await handleStartupFailure(id, error: error)
      return
    }

    guard var activeCapture = capture, activeCapture.id == id else {
      overlay(session.runtimeMeasurements, captureID: id)
      await session.cancel()
      overlay(session.runtimeMeasurements, captureID: id)
      return
    }
    overlay(session.runtimeMeasurements, captureID: id)
    activeCapture.processingSession = session
    activeCapture.isStarting = false
    capture = activeCapture
    guard await continueCapture(id) else { return }
    guard let current = capture, current.id == id else { return }
    guard await continueCapture(id) else { return }
    if current.holdAccepted {
      startProcessingUpdates(id, session: session)
    }
    observeAudioReadiness(id)
    guard let current = capture, current.id == id else { return }
    if current.releaseRequested, let stopOrigin = current.stopOrigin {
      await finish(stopOrigin: stopOrigin)
    }
  }

  private func startProcessingUpdates(
    _ id: UUID,
    session: any DictationProcessingSession
  ) {
    guard var capture, capture.id == id else { return }
    capture.processingUpdatesTask = Task { @MainActor [weak self] in
      do {
        for try await update in session.updates {
          guard let self else { return }
          guard self.applyProcessingUpdate(update, to: id) else { return }
        }
      } catch {
        self?.scheduleSourceFailure(id, error: error)
      }
    }
    self.capture = capture
  }

  private func scheduleSourceFailure(_ id: UUID, error: Error) {
    guard var capture, capture.id == id,
      !capture.cancelRequested,
      !capture.isTerminating,
      capture.sourceFailureTask == nil
    else { return }
    if let engine = capture.engine {
      overlay(engine.runtimeMeasurements, captureID: id)
    }
    if let session = capture.processingSession {
      overlay(session.runtimeMeasurements, captureID: id)
    }
    recordFailureIfMissing(.sourceFailure, captureID: id)
    let message = message(for: error)
    let task = Task { @MainActor [weak self] in
      guard let self else { return }
      await self.completeSourceFailure(id, message: message)
    }
    capture.sourceFailureTask = task
    self.capture = capture
    phase = .failed(message)
    recordMeasurement(.phasePublished, at: clock.now(), captureID: id)
    eventObserver?(DictationCoordinatorEvent(
      phase: phase,
      terminal: nil,
      context: contextForCapture(capture, failureStage: .capture)
    ))
  }

  private func completeSourceFailure(_ id: UUID, message: String) async {
    guard let current = capture, current.id == id, !current.isTerminating else { return }
    let draft = nonempty(current.processingSession?.recoverableTranscript)
    let retry = draft == nil ? current.processingSession?.takeRecognitionRetry() : nil
    if current.processingSession != nil {
      await cancelProcessingSession(id)
    } else if let engine = current.engine {
      overlay(engine.runtimeMeasurements, captureID: id)
      await release(engine)
      overlay(engine.runtimeMeasurements, captureID: id)
      guard var active = capture, active.id == id else { return }
      active.engine = nil
      capture = active
    }
    guard var active = capture, active.id == id else { retry?.audio.discard(); return }
    if active.cancelRequested {
      retry?.audio.discard()
      active.sourceFailureTask = nil
      capture = active
      await completeCancellation(id)
      return
    }
    active.sourceFailureTask = nil
    capture = active
    let recoveryMessage = installRecognitionRecovery(id, draft: draft, retry: retry) ?? message
    await terminate(
      id,
      phase: .failed(recoveryMessage),
      cancelEditor: active.mode == .focused,
      failureStage: .capture
    )
  }

  private func applyProcessingUpdate(
    _ update: DictationTextUpdate,
    to id: UUID
  ) -> Bool {
    guard var capture, capture.id == id else { return false }
    guard !capture.cancelRequested,
      !capture.isTerminating,
      !capture.isFinishing
    else { return false }
    guard update.generation > capture.generation,
      update.stableText.hasPrefix(capture.stablePrefix)
    else {
      return true
    }
    capture.generation = update.generation
    capture.stablePrefix = update.stableText
    let editor = capture.editor
    let mode = capture.mode
    self.capture = capture
    if mode == .focused {
      editor?.updateFocusedDictation(provisionalText: update.displayText)
    }
    return true
  }

  private func drainProcessingUpdates(_ id: UUID) async {
    guard let activeCapture = capture,
      activeCapture.id == id,
      let task = activeCapture.processingUpdatesTask
    else { return }
    task.cancel()
    await task.value
    guard var capture, capture.id == id else { return }
    capture.processingUpdatesTask = nil
    self.capture = capture
  }

  func finish() async {
    let stopOrigin = DictationStopOrigin.toolbarAction(clock.now())
    await finish(stopOrigin: stopOrigin)
  }

  private func finish(stopOrigin proposedOrigin: DictationStopOrigin) async {
    guard var capture, !capture.isTerminating, !capture.cancelRequested,
      capture.deferredStartupFailureMessage == nil,
      capture.sourceFailureTask == nil
    else { return }
    if capture.stopOrigin == nil {
      capture.stopOrigin = proposedOrigin
      if let releasedAt = proposedOrigin.physicalReleaseAt {
        recordMeasurement(.physicalRelease, at: releasedAt, captureID: capture.id)
      }
    }
    guard let stopOrigin = capture.stopOrigin else { return }
    if activeShortcutSessions.contains(capture.id),
      capture.previousPresentation != nil,
      (!capture.holdAccepted || capture.physicalReleaseReceipt == nil)
    {
      capture.releaseRequested = true
      self.capture = capture
      quietAudioFeedback(capture.id)
      return
    }
    if capture.isStarting {
      capture.releaseRequested = true
      self.capture = capture
      quietAudioFeedback(capture.id)
      return
    }
    guard !capture.isFinishing else { return }
    guard capture.engine != nil || capture.processingSession != nil else { return }
    capture.isFinishing = true
    self.capture = capture
    setPhase(.finalizing)

    if let processingSession = capture.processingSession {
      await finishProcessingCapture(
        capture.id,
        session: processingSession,
        stopOrigin: stopOrigin
      )
      return
    }

    guard let engine = capture.engine else { return }

    setSourceFinishing(capture.id, true)
    recordMeasurement(.stopRequested, at: clock.now(), captureID: capture.id)
    let rawText: String?
    do {
      rawText = try await engine.finish(stopOrigin: stopOrigin)
      overlay(engine.runtimeMeasurements, captureID: capture.id)
      recordMeasurement(.asrFinal, at: clock.now(), captureID: capture.id)
      setSourceFinishing(capture.id, false)
    } catch {
      overlay(engine.runtimeMeasurements, captureID: capture.id)
      setSourceFinishing(capture.id, false)
      if await deferUnavailableReplay(error, id: capture.id) { return }
      recordFailureIfMissing(.sourceFailure, captureID: capture.id)
      guard await continueCapture(capture.id) else { return }
      if let recording = error as? UntranscribedDictationRecording {
        await recoverUntranscribedRecording(recording, captureID: capture.id)
        return
      }
      await terminate(
        capture.id,
        phase: .failed(message(for: error)),
        cancelEditor: capture.mode == .focused,
        failureStage: .capture
      )
      return
    }
    guard await continueCapture(capture.id) else { return }
    guard let rawText = nonempty(rawText) else {
      await terminate(
        capture.id,
        phase: .failed("No speech detected."),
        cancelEditor: capture.mode == .focused,
        outcome: .noSpeech,
        failureStage: .capture
      )
      return
    }

    let savesHistory = historyEnabled()
    var record = DictationHistoryRecord(
      id: capture.id,
      mode: capture.mode,
      engine: engine.kind,
      startedAt: capture.startedAt,
      completedAt: Date(),
      rawTranscript: rawText,
      cleanupOutcome: .pending,
      destination: capture.mode == .focused ? capture.destination : nil,
      insertionOutcome: .pending
    )
    setCleanupOutcome(.pending, captureID: capture.id)
    guard let historyIsDurable = await updateHistory(
      record,
      captureID: capture.id,
      enabled: savesHistory
    ) else { return }

    setPhase(.cleaning)
    let cleanedText: String
    do {
      cleanedText = try await cleaner.clean(rawText)
      guard await continueCapture(capture.id) else { return }
      recordMeasurement(.cleanupDecisionCompleted, at: clock.now(), captureID: capture.id)
      record.cleanedTranscript = cleanedText
      record.cleanupOutcome = .cleaned
      setCleanupOutcome(.cleaned, captureID: capture.id)
    } catch {
      guard await continueCapture(capture.id) else { return }
      if case .usedRaw(let provenance)? = error as? FoundationModelCleanupError {
        setCleanupFallbackProvenance(provenance, captureID: capture.id)
      }
      recordMeasurement(.cleanupDecisionCompleted, at: clock.now(), captureID: capture.id)
      cleanedText = rawText
      record.cleanupOutcome = .usedRaw
      setCleanupOutcome(.usedRaw, captureID: capture.id)
    }

    if capture.mode == .focused {
      await finishFocused(
        capture.id,
        text: cleanedText,
        record: record,
        savesHistory: savesHistory,
        historyIsDurable: historyIsDurable
      )
    } else {
      await finishSmart(
        capture.id,
        text: cleanedText,
        dictatedText: rawText,
        record: record,
        savesHistory: savesHistory,
        historyIsDurable: historyIsDurable
      )
    }
  }

  private func finishProcessingCapture(
    _ id: UUID,
    session: any DictationProcessingSession,
    stopOrigin: DictationStopOrigin
  ) async {
    let result: DictationProcessingResult
    do {
      result = try await session.finish(stopOrigin: stopOrigin)
    } catch {
      overlay(session.runtimeMeasurements, captureID: id)
      await drainProcessingUpdates(id)
      overlay(session.runtimeMeasurements, captureID: id)
      if await deferUnavailableReplay(error, id: id) { return }
      recordFailureIfMissing(
        (error as? StreamingDictationProcessorError) == .noSpeech ? .noSpeech : .processingFailure,
        captureID: id
      )
      guard await continueCapture(id) else { return }
      guard let capture, capture.id == id else { return }
      if let recording = error as? UntranscribedDictationRecording {
        await recoverUntranscribedRecording(recording, captureID: id)
        return
      }
      let draft = nonempty(session.recoverableTranscript)
      let retry = draft == nil ? session.takeRecognitionRetry() : nil
      let failureMessage = installRecognitionRecovery(id, draft: draft, retry: retry)
        ?? message(for: error)
      await terminate(
        id,
        phase: .failed(failureMessage),
        cancelEditor: capture.mode == .focused,
        outcome: (error as? StreamingDictationProcessorError) == .noSpeech ? .noSpeech : nil,
        failureStage: .capture
      )
      return
    }

    await drainProcessingUpdates(id)
    overlay(session.runtimeMeasurements, captureID: id)
    guard await continueCapture(id) else { return }
    guard let capture, capture.id == id else { return }
    if let expectedContext = capture.captureContext {
      let acknowledgementIsAccepted: Bool
      switch result.recognitionContextAcknowledgement {
      case .applied(let context), .unsupported(let context):
        acknowledgementIsAccepted = context == expectedContext
      case .rejected, nil:
        acknowledgementIsAccepted = false
      }
      guard result.captureContext == expectedContext,
        acknowledgementIsAccepted
      else {
        await terminate(
          id,
          phase: .failed(message(for: StreamingDictationProcessorError.captureContextMismatch)),
          cancelEditor: capture.mode == .focused,
          diagnosticFailure: .processingFailure,
          failureStage: .capture
        )
        return
      }
    }
    latestProcessingResult = result
    setCleanupFallbackProvenance(result.cleanupFallbackProvenance, captureID: id)
    overlay(result.measurements, captureID: id)

    let savesHistory = historyEnabled()
    var record = DictationHistoryRecord(
      id: id,
      mode: capture.mode,
      engine: capture.selectedEngine,
      startedAt: capture.startedAt,
      completedAt: Date(),
      rawTranscript: result.rawTranscript,
      cleanedTranscript: result.cleanedTranscript,
      cleanupOutcome: result.cleanupOutcome,
      destination: capture.mode == .focused ? capture.destination : nil,
      insertionOutcome: .pending
    )
    record.vocabularyUnavailable = result.vocabularyUnavailable ? true : nil
    setPhase(.cleaning)
    guard let historyIsDurable = await updateHistory(
      record,
      captureID: id,
      enabled: savesHistory
    ) else { return }

    if capture.mode == .focused {
      await finishFocused(
        id,
        text: result.insertedText,
        record: record,
        savesHistory: savesHistory,
        historyIsDurable: historyIsDurable
      )
    } else {
      await finishSmart(
        id,
        text: result.insertedText,
        dictatedText: result.dictionaryBaseline ?? result.rawTranscript,
        record: record,
        vocabularySwaps: result.vocabularySwaps,
        protectedDictionaryForms: result.protectedDictionaryForms,
        trustedRoutingText: result.trustedRoutingText,
        savesHistory: savesHistory,
        historyIsDurable: historyIsDurable
      )
    }
  }

  func cancel() async {
    await cancel(origin: .user)
  }

  var unfinishedCaptureID: UUID? { capture?.id }
  var isCapturingIntoNote: Bool { capture?.mode == .focused }

  func cancelForShutdown() async {
    isShuttingDown = true
    finishNoteClean(reason: .superseded)
    await cancel(origin: .shutdown)
  }

  private func cancel(origin: CancellationOrigin) async {
    guard !replayCommitInFlight else { return }
    discardRecognitionRetry()
    cancelInboxAdvice()
    if let id = shortcutID {
      await cancelArmedShortcut(id)
    }
    guard let capture, !capture.isTerminating, !capture.cancelRequested else {
      return
    }
    await cancelActiveCapture(capture.id, origin: origin)
  }

  private func cancelActiveCapture(_ id: UUID, origin: CancellationOrigin = .user) async {
    guard !replayCommitInFlight else { return }
    guard let capture, capture.id == id, !capture.isTerminating else { return }
    guard capture.processingSession != nil || !capture.isSourceFinishing else {
      return
    }
    let captureContextTask = capture.captureContextTask
    let startupTask = capture.startupTask
    let deferredStartupFailureTask = capture.deferredStartupFailureTask
    let deferredFinishTask = capture.deferredFinishTask
    requestCancellation(id, at: clock.now(), origin: origin)

    captureContextTask?.cancel()
    startupTask?.cancel()
    deferredStartupFailureTask?.cancel()
    deferredFinishTask?.cancel()
    _ = await captureContextTask?.result
    await startupTask?.value
    await deferredStartupFailureTask?.value

    guard let current = self.capture, current.id == id, !current.isTerminating else {
      return
    }
    if let routingTask = current.routingTask {
      routingTask.cancel()
      _ = await routingTask.value
      if var latest = self.capture, latest.id == id {
        latest.routingTask = nil
        self.capture = latest
      }
      await deferredFinishTask?.value
      await completeCancellation(id)
    } else if current.processingSession != nil {
      await cancelProcessingSession(id)
      await deferredFinishTask?.value
      await completeCancellation(id)
    } else {
      await deferredFinishTask?.value
      _ = await compensateFocusedPersistence(id)
      guard let current = self.capture, current.id == id, !current.isTerminating else {
        return
      }
      guard !current.isStarting, !current.isFinishing else { return }
      await completeCancellation(id)
    }
  }

  private func setSourceFinishing(_ id: UUID, _ isFinishing: Bool) {
    guard var capture, capture.id == id else { return }
    capture.isSourceFinishing = isFinishing
    self.capture = capture
  }

  private func holdThresholdElapsed(_ id: UUID) async {
    guard shortcutID == id else { return }
    acceptArmedShortcut(id)
  }

  private func acceptArmedShortcut(_ id: UUID) {
    guard shortcutID == id, var active = capture, active.id == id,
      !active.cancelRequested
    else { return }
    active.holdAccepted = true
    active.holdAuthorization?.accept()
    if active.mode == .smartCapture { noteCleaner?.prewarm() }
    clearArmedShortcut()
    if let failureMessage = active.deferredStartupFailureMessage {
      let cancelEditor = active.mode == .focused
      active.deferredStartupFailureTask = Task { @MainActor [weak self] in
        await self?.completeDeferredStartupFailure(
          id,
          message: failureMessage,
          cancelEditor: cancelEditor
        )
      }
      capture = active
      return
    }
    clearPreviousPresentation()
    scheduleDeferredFinishIfReady(&active)
    capture = active
    if let session = active.processingSession {
      startProcessingUpdates(id, session: session)
    }
    if active.audioReady {
      observeAudioReadiness(id)
    } else if !active.releaseRequested, active.physicalReleaseReceipt == nil, phase == .arming {
      eventObserver?(DictationCoordinatorEvent(phase: .arming, terminal: nil, context: currentContext()))
    }
  }

  private func scheduleDeferredFinishIfReady(_ active: inout Capture) {
    guard active.holdAccepted,
      active.physicalReleaseReceipt?.isShort == false,
      active.releaseRequested,
      active.deferredFinishTask == nil,
      let stopOrigin = active.stopOrigin
    else { return }
    active.deferredFinishTask = Task { @MainActor [weak self] in
      await Task.yield()
      guard !Task.isCancelled else { return }
      await self?.finish(stopOrigin: stopOrigin)
    }
  }

  private func cancelArmedShortcut(_ id: UUID) async {
    guard shortcutID == id, let active = capture, active.id == id else { return }
    let pendingContext = active.captureContextTask
    let pendingStartup = active.startupTask
    let pendingThreshold = holdTask
    requestCancellation(id, at: clock.now())
    clearArmedShortcut()
    pendingThreshold?.cancel()
    pendingContext?.cancel()
    pendingStartup?.cancel()
    _ = await pendingContext?.result
    await pendingStartup?.value
    guard self.capture?.id == id else { return }
    await cancelProcessingSession(id)
    await completeCancellation(id)
  }

  private func clearArmedShortcut() {
    shortcutID = nil
    holdTask = nil
  }

  private func clearPreviousPresentation() {
    finishNoteClean(reason: .superseded)
    discardRecognitionRetry()
    cancelInboxAdvice()
    copyableTranscript = nil
    copyableTranscriptCaptureID = nil
    recoveryReceipt = nil
    recoveryAction = nil
    pendingRoutingAmbiguity = nil
    routingAmbiguity = nil
  }

  private func requestCancellation(
    _ id: UUID, at instant: ContinuousClock.Instant, origin: CancellationOrigin = .user
  ) {
    guard var active = capture, active.id == id, !active.cancelRequested else { return }
    active.cancellationOrigin = origin
    active.holdAuthorization?.cancel()
    if active.processingSession != nil {
      active.generation &+= 1
    }
    capture = active
    quietAudioFeedback(id)
    recordMeasurement(.cancellationRequested, at: instant, captureID: id)
    rollbackEditor(id)
  }

  private func previousPresentationSnapshot() -> PreviousPresentation {
    PreviousPresentation(
      copyableTranscript: copyableTranscript,
      copyableTranscriptCaptureID: copyableTranscriptCaptureID,
      recoveryReceipt: recoveryReceipt,
      recoveryAction: recoveryAction,
      pendingRoutingAmbiguity: pendingRoutingAmbiguity,
      routingAmbiguity: routingAmbiguity
    )
  }

  private func takePreviousPresentation(_ id: UUID) -> PreviousPresentation? {
    guard var active = capture, active.id == id else { return nil }
    let previousPresentation = active.previousPresentation
    active.previousPresentation = nil
    capture = active
    return previousPresentation
  }

  private func restorePreviousPresentation(_ previousPresentation: PreviousPresentation) {
    copyableTranscript = previousPresentation.copyableTranscript
    copyableTranscriptCaptureID = previousPresentation.copyableTranscriptCaptureID
    recoveryReceipt = previousPresentation.recoveryReceipt
    recoveryAction = previousPresentation.recoveryAction
    pendingRoutingAmbiguity = previousPresentation.pendingRoutingAmbiguity
    routingAmbiguity = previousPresentation.routingAmbiguity
  }

  private func allocateCaptureContextGeneration() -> UInt64 {
    let generation = nextCaptureContextGeneration
    nextCaptureContextGeneration &+= 1
    return generation
  }

  private func isStartAuthorized(_ id: UUID) -> Bool {
    guard let capture, capture.id == id else { return false }
    return !capture.cancelRequested && !capture.isTerminating
  }

  private func observeAudioReadiness(_ id: UUID, level: Float? = nil) {
    guard var active = capture, active.id == id, canPublishAudioFeedback(active) else {
      return
    }
    if let level {
      guard level.isFinite else { return }
      active.pendingAudioLevel = min(max(level, 0), 1)
    }
    if !active.audioReady {
      active.audioReady = true
      capture = active
      recordMeasurement(.audioReadyObserved, at: clock.now(), captureID: id)
    } else {
      capture = active
    }
    guard active.holdAccepted else { return }
    let pendingLevel = active.pendingAudioLevel
    active.pendingAudioLevel = nil
    capture = active
    setPhase(.listening(mode: active.mode, engine: active.selectedEngine))
    guard let current = capture, current.id == id, current.holdAccepted,
      current.audioReady, canPublishAudioFeedback(current)
    else { return }
    if let pendingLevel {
      levelObserver?(pendingLevel)
    }
  }

  private func canPublishAudioFeedback(_ capture: Capture) -> Bool {
    !capture.cancelRequested
      && !capture.isTerminating
      && !capture.isFinishing
      && !capture.isSourceFinishing
      && !capture.releaseRequested
      && capture.stopOrigin == nil
      && capture.physicalReleaseReceipt == nil
      && capture.sourceFailureTask == nil
      && capture.deferredStartupFailureMessage == nil
  }

  private func quietAudioFeedback(_ id: UUID) {
    guard var active = capture, active.id == id else { return }
    active.audioReady = false
    active.pendingAudioLevel = nil
    capture = active
    levelObserver?(0)
  }

  private func finishFocused(
    _ id: UUID,
    text: String,
    record: DictationHistoryRecord,
    savesHistory: Bool,
    historyIsDurable: Bool
  ) async {
    guard let capture, capture.id == id else { return }
    var record = record
    setPipelineStage(.save, captureID: id)
    guard let editor = capture.editor, let commitReceipt = commitFocusedDictation(id, editor, text)
    else {
      focusedDictationDidFail?(id)
      record.insertionOutcome = .unsaved
      guard let durable = await updateHistory(record, captureID: id, enabled: savesHistory)
      else { return }
      await unsaved(
        id,
        text: text,
        historyIsDurable: durable || historyIsDurable,
        failureStage: .save,
        failureProvenance: .insertion
      )
      return
    }
    let committedNoteID = saver.focusedDictationNoteID
    // Fleck's own insertion is not the user's edit, so the note's earlier comparison ends here.
    saver.forgetLearning(noteID: committedNoteID)
    recordMeasurement(.insertionCommitted, at: clock.now(), captureID: id)
    setFocusedCommitReceipt(commitReceipt, captureID: id)
    publishSaveContext(captureID: id)
    do {
      let persistenceReceipt = try await saver.flushFocusedDictationSave(captureID: id)
      recordMeasurement(.persistenceCompleted, at: clock.now(), captureID: id)
      setFocusedPersistenceReceipt(persistenceReceipt, captureID: id)
      if isCancellationRequested(id) {
        focusedDictationDidFail?(id)
        _ = await compensateFocusedPersistence(id)
        await completeCancellation(id)
        return
      }
      guard await continueCapture(id) else {
        focusedDictationDidFail?(id)
        return
      }
      record.insertionOutcome = .saved
      guard await updateHistory(record, captureID: id, enabled: savesHistory) != nil else {
        focusedDictationDidFail?(id)
        return
      }
      focusedDictationDidPersist?(id)
      finalizeFocusedCommit(id)
      if noteCleaner != nil { reportNoteClean(id, replaced: false, reason: .focused, since: clock.now()) }
      saver.learnFromFocusedDictation(
        captureID: id, noteID: commitReceipt.replacedSelection ? nil : committedNoteID, text: text
      )
      await terminate(
        id,
        phase: .idle,
        cancelEditor: false,
        outcome: .saved(
          mode: .focused,
          cleanup: record.cleanupOutcome,
          destination: record.destination
        )
      )
    } catch {
      focusedDictationDidFail?(id)
      guard await continueCapture(id) else { return }
      record.insertionOutcome = .unsaved
      guard let durable = await updateHistory(record, captureID: id, enabled: savesHistory)
      else { return }
      await unsaved(
        id,
        text: text,
        historyIsDurable: durable || historyIsDurable,
        failureStage: .save,
        failureProvenance: .persistence
      )
    }
  }

  private func finishSmart(
    _ id: UUID,
    text: String,
    dictatedText: String,
    record: DictationHistoryRecord,
    vocabularySwaps: [VocabularySwap] = [],
    protectedDictionaryForms: [String] = [],
    trustedRoutingText: String? = nil,
    savesHistory: Bool,
    historyIsDurable: Bool
  ) async {
    guard await continueCapture(id) else { return }
    var record = record
    setPhase(.routing)
    let candidates = saver.activeDestinations()
    let inbox = candidates.first {
      $0.destination.title.caseInsensitiveCompare("Inbox") == .orderedSame
    }
    guard var activeCapture = capture, activeCapture.id == id else { return }
    recordMeasurement(.routingRequested, at: clock.now(), captureID: id)
    let routingTask = Task { @MainActor [router, clock, routingBudget] in
      let shortlist = RoutingShortlist()
      let started = clock.now()
      let routingDeadline = started.advanced(by: routingBudget)
      do {
        let decision = try await runWithinDictationDeadline(routingDeadline, clock: clock) {
          await RecognizedCapture.$text.withValue(record.rawTranscript) {
            await SpokenViewRouting.route(
              router: router,
              transcript: text,
              vocabularySwaps: vocabularySwaps,
              protectedDictionaryForms: protectedDictionaryForms,
              trustedRoutingText: trustedRoutingText,
              candidates: candidates,
              inboxID: inbox?.destination.noteID,
              onShortlist: { if !Task.isCancelled { shortlist.choices = $0 } }
            )
          }
        }
        DictationRoutingDiagnostics.log(
          decision: decision, candidates: candidates.count, hasInbox: inbox != nil,
          elapsed: started.duration(to: clock.now()), failure: nil
        )
        return decision
      } catch {
        DictationRoutingDiagnostics.log(
          decision: nil, candidates: candidates.count, hasInbox: inbox != nil,
          elapsed: started.duration(to: clock.now()), failure: error
        )
        return .ambiguous(shortlist.choices)
      }
    }
    activeCapture.routingTask = routingTask
    capture = activeCapture
    let routingDecision = await routingTask.value
    if var latest = capture, latest.id == id {
      latest.routingTask = nil
      capture = latest
    }
    guard await continueCapture(id) else { return }
    recordMeasurement(.routingDecision, at: clock.now(), captureID: id)
    var suggestedChoices: [DictationRoutingChoice]?
    var destinationID: UUID?
    let filingPlan: DictationFilingPlan?
    switch routingDecision {
    case .filing(let plan)
      where plan.text.utf8.elementsEqual(text.utf8) && plan.isValid(against: candidates):
      filingPlan = plan
      destinationID = plan.reviewInboxID ?? plan.outputs.first?.destinationID
      suggestedChoices = nil
    case .resolved(let routedID)
      where routedID != inbox?.destination.noteID
        && candidates.contains(where: { $0.destination.noteID == routedID }):
      destinationID = routedID
      suggestedChoices = nil
      filingPlan = nil
    case .inbox:
      destinationID = inbox?.destination.noteID
      suggestedChoices = nil
      filingPlan = nil
    case .ambiguous(let choices):
      destinationID = inbox?.destination.noteID
      suggestedChoices = choices
      filingPlan = nil
    default:
      destinationID = inbox?.destination.noteID
      suggestedChoices = []
      filingPlan = nil
    }

    if filingPlan == nil, let targetID = destinationID, targetID != inbox?.destination.noteID,
      !saver.activeDestinations().contains(where: { current in
        current.destination.noteID == targetID && candidates.contains(current)
      })
    {
      destinationID = nil
      suggestedChoices = []
    }

    do {
      // A receipt is the save commit boundary: a later cancellation must compensate it.
      let savedDeferred = replayingPendingDictationID == id
        || pendingDictations?.isCheckpointed(id) == true
      if savedDeferred {
        replayCommitInFlight = true
      }
      defer { replayCommitInFlight = false }
      publishSaveContext(captureID: id)
      let receipt: DictationInsertionReceipt
      if let filingPlan {
        do {
          receipt = try await saver.saveSmartFiling(filingPlan, captureID: id)
        } catch DictationFilingSaveError.invalidPlan {
          guard await continueCapture(id) else { return }
          destinationID = nil
          suggestedChoices = []
          receipt = try await saveSingleSmartCapture(text: text, id: id, destinationID: nil)
        }
      } else {
        receipt = try await saveSingleSmartCapture(text: text, id: id, destinationID: destinationID)
      }
      let saveCompletedAt = clock.now()
      recordMeasurement(.insertionCommitted, at: saveCompletedAt, captureID: id)
      recordMeasurement(.persistenceCompleted, at: saveCompletedAt, captureID: id)
      record.insertionOutcome = .saved
      let didCreateInbox = receipt.filing == nil
        ? destinationID == nil
        : filingPlan?.newInboxID == receipt.noteID
      let createdInbox = didCreateInbox
        ? DictationDestination(noteID: receipt.noteID, title: "Inbox")
        : nil
      let destinationSnapshot = saver.activeDestinations()
      record.destination = destinationSnapshot.first {
        $0.destination.noteID == receipt.noteID
      }?.destination ?? createdInbox ?? candidates.first {
        $0.destination.noteID == receipt.noteID
      }?.destination
      if let filing = receipt.filing {
        let names = destinationSnapshot.map(\.destination) + candidates.map(\.destination)
          + [createdInbox].compactMap { $0 }
        record.filedDestinations = filedDestinations(for: filing, names: names)
      }
      let reviewText = receipt.filing != nil && filingPlan?.reviewInboxID == receipt.noteID
        ? filingPlan?.reviewText
        : nil
      let hasUnresolvedInbox = reviewText != nil || (suggestedChoices != nil
        && (receipt.noteID == inbox?.destination.noteID || createdInbox != nil))
      let needsReview = offersInboxReview && hasUnresolvedInbox
      record.requiresInboxReview = needsReview ? true : nil
      if isCancellationRequested(id) {
        await cancelCommittedSmartCapture(
          id,
          record: record,
          text: text,
          receipt: receipt,
          savesHistory: savesHistory
        )
        return
      }
      guard isActive(id) else { return }
      let keepsReviewOnScreen = replayingPendingDictationID == id && pendingRoutingAmbiguity != nil
      if !keepsReviewOnScreen {
        recoveryReceipt = receipt
        recoveryAction = .undo
        filedCapture = receipt.noteID == inbox?.destination.noteID || createdInbox != nil ? nil : (id, text)
      }
      if savesHistory {
        _ = await historyController.save(record)
      }
      if isCancellationRequested(id) {
        await cancelCommittedSmartCapture(
          id,
          record: record,
          text: text,
          receipt: receipt,
          savesHistory: savesHistory
        )
        return
      }
      guard isActive(id) else { return }
      if needsReview && !keepsReviewOnScreen {
        discardLocalCorrectionsIfHistoryDisabled()
        let rankedSuggestions = localCorrections.prioritize(
          suggestedChoices ?? [],
          transcript: reviewText ?? text,
          candidates: saver.activeDestinations(),
          history: historyController.records,
          now: clock.now()
        )
        let choices = destinationChoices(
          suggested: rankedSuggestions,
          candidates: candidates,
          inboxID: receipt.noteID
        )
        let ambiguity = DictationRoutingAmbiguity(
          captureID: id,
          choices: choices
        )
        pendingRoutingAmbiguity = PendingRoutingAmbiguity(
          ambiguity: ambiguity,
          receipt: receipt,
          record: record,
          inboxID: receipt.noteID,
          savesHistory: savesHistory,
          reviewText: reviewText
        )
        routingAmbiguity = ambiguity
        recordMeasurement(.ambiguityPresented, at: clock.now(), captureID: id)
      }
      if let destination = record.destination {
        await terminate(
          id,
          phase: .saved(destination),
          cancelEditor: false,
          outcome: .saved(
            mode: .smartCapture,
            cleanup: record.cleanupOutcome,
            destination: destination
          )
        )
      } else {
        await terminate(
          id,
          phase: .idle,
          cancelEditor: false,
          outcome: .saved(
            mode: .smartCapture,
            cleanup: record.cleanupOutcome,
            destination: nil
          )
        )
      }
      let startsInboxAdvice: (@MainActor (DictationInsertionReceipt) -> Void)?
      if needsReview, !keepsReviewOnScreen, let suggestedChoices {
        startsInboxAdvice = { [weak self] current in
          self?.beginInboxAdvice(
            receipt: current, transcript: text, suggested: suggestedChoices,
            evidenceCandidates: candidates, vocabularySwaps: vocabularySwaps
          )
        }
      } else {
        startsInboxAdvice = nil
        if needsReview {
          reportInboxAdvice(
            stage: "admission", result: "skipped",
            reason: (keepsReviewOnScreen
              ? InboxAdviceReason.reviewOwned : InboxAdviceReason.noChoices).rawValue,
            candidates: nil, since: clock.now()
          )
        }
      }
      let startedNoteClean = beginNoteClean(
        id,
        receipt: receipt,
        rawText: text,
        dictatedText: dictatedText,
        heardText: record.rawTranscript,
        protectedForms: protectedDictionaryForms,
        destinationTitle: !hasUnresolvedInbox && destinationID == receipt.noteID && receipt.noteID != inbox?.destination.noteID
          ? destinationSnapshot.first { $0.destination.noteID == receipt.noteID }?.destination.title
          : nil,
        savesHistory: savesHistory,
        ownsPresentation: !keepsReviewOnScreen,
        eligible: filingPlan == nil && receipt.filing == nil,
        afterwards: { startsInboxAdvice?($0) }
      )
      if !startedNoteClean { startsInboxAdvice?(receipt) }
    } catch {
      guard await continueCapture(id) else { return }
      record.insertionOutcome = .unsaved
      record.destination = candidates.first { $0.destination.noteID == destinationID }?.destination
      guard let durable = await updateHistory(record, captureID: id, enabled: savesHistory)
      else { return }
      await unsaved(
        id,
        text: text,
        historyIsDurable: durable || historyIsDurable,
        failureStage: .save,
        failureProvenance: .persistence
      )
    }
  }

  private func unsaved(
    _ id: UUID,
    text: String,
    historyIsDurable: Bool,
    failureStage: DictationPipelineStage,
    failureProvenance: DictationFailureProvenance? = nil
  ) async {
    guard let capture, capture.id == id else { return }
    let preservesPreviousUndo = replayingPendingDictationID == id && recoveryAction == .undo
      && recoveryReceipt.map { $0.captureID != id } == true
    copyableTranscript = text
    copyableTranscriptCaptureID = id
    if !preservesPreviousUndo {
      recoveryAction = historyIsDurable ? .openHistory : .copy
      if replayingPendingDictationID == id { replayUnsavedCaptureID = id }
    }
    await terminate(
      id,
      phase: .failed("Unable to save dictation."),
      cancelEditor: capture.mode == .focused,
      failureStage: failureStage,
      failureProvenance: failureProvenance
    )
  }

  private func destinationChoices(
    suggested: [DictationRoutingChoice],
    candidates: [DictationRoutingCandidate],
    inboxID: UUID
  ) -> [DictationRoutingChoice] {
    let manualCandidates = candidates.filter { $0.destination.noteID != inboxID }
    let titleCounts = Dictionary(grouping: manualCandidates) {
      normalizedTitle($0.destination.title)
    }.mapValues(\.count)
    var seen = Set<UUID>()
    var choices: [DictationRoutingChoice] = []

    for suggestion in suggested {
      guard let candidate = manualCandidates.first(where: {
        $0.destination == suggestion.destination
      }), seen.insert(candidate.destination.noteID).inserted else { continue }
      choices.append(.init(
        destination: candidate.destination,
        contextHint: titleCounts[normalizedTitle(candidate.destination.title), default: 0] > 1
          ? candidate.presentationContext ?? suggestion.contextHint
          : suggestion.contextHint
      ))
    }

    for candidate in manualCandidates
      where seen.insert(candidate.destination.noteID).inserted
    {
      choices.append(.init(
        destination: candidate.destination,
        contextHint: candidate.presentationContext ?? ""
      ))
    }
    return choices
  }

  private func normalizedTitle(_ title: String) -> String {
    title.split(whereSeparator: \Character.isWhitespace)
      .joined(separator: " ")
      .lowercased()
  }

  private func filedDestinations(
    for filing: DictationFilingCommit,
    names: [DictationDestination]
  ) -> [DictationDestination] {
    var seen = Set<UUID>()
    return filing.insertions.compactMap { insertion in
      guard seen.insert(insertion.noteID).inserted else { return nil }
      return names.first { $0.noteID == insertion.noteID }
    }
  }

  private func preserveFailedUndoRecovery(
    _ id: UUID,
    record: DictationHistoryRecord,
    text: String,
    receipt: DictationInsertionReceipt,
    savesHistory: Bool
  ) async {
    guard let capture, capture.id == id, !capture.isTerminating else { return }
    var record = record
    record.insertionOutcome = .saved
    if savesHistory { await historyController.save(record) }
    guard self.capture?.id == id else { return }
    recoveryReceipt = receipt
    copyableTranscript = text
    copyableTranscriptCaptureID = id
    recoveryAction = .openDestination(receipt.noteID)
    await terminate(
      id,
      phase: .failed("Dictation was saved but could not be undone."),
      cancelEditor: false,
      diagnosticFailure: .persistenceFailure
    )
  }

  private func cancelCommittedSmartCapture(
    _ id: UUID,
    record: DictationHistoryRecord,
    text: String,
    receipt: DictationInsertionReceipt,
    savesHistory: Bool
  ) async {
    guard isCancellationRequested(id) else { return }
    if await saver.undoSmartCapture(receipt) {
      recordMeasurement(.compensationCompleted, at: clock.now(), captureID: id)
      recoveryReceipt = nil
      recoveryAction = nil
      clearRoutingAmbiguity(captureID: id)
      await completeCancellation(id)
    } else {
      await preserveFailedUndoRecovery(
        id,
        record: record,
        text: text,
        receipt: receipt,
        savesHistory: savesHistory
      )
    }
  }

  private func updateHistory(
    _ record: DictationHistoryRecord,
    captureID: UUID,
    enabled: Bool
  ) async -> Bool? {
    guard enabled else {
      return await continueCapture(captureID) ? false : nil
    }
    let saved = await historyController.save(record)
    return await continueCapture(captureID) ? saved : nil
  }

  private func completeCancellation(_ id: UUID) async {
    guard isCancellationRequested(id) else { return }
    guard let capture, capture.id == id else { return }
    if capture.processingSession != nil {
      await cancelProcessingSession(id)
      guard let current = self.capture, current.id == id, !current.isTerminating else {
        return
      }
    }
    guard let current = self.capture, current.id == id else { return }
    guard current.focusedCommitReceipt == nil
      || current.focusedEditorRollbackSucceeded
    else {
      await failUnsafeFocusedCancellation(id)
      return
    }
    guard await compensateFocusedPersistence(id) else {
      await failUnsafeFocusedCancellation(id)
      return
    }
    await terminate(id, phase: .idle, cancelEditor: true, deleteHistory: true)
    recordMeasurement(.cancellationDrained, at: clock.now(), captureID: id)
    freezeMeasurements(captureID: id)
  }

  private func cancelProcessingSession(_ id: UUID) async {
    guard var capture, capture.id == id,
      let session = capture.processingSession
    else { return }
    if let task = capture.processingSessionCancellationTask {
      await task.value
      return
    }
    let task = Task { @MainActor [weak self, session] in
      self?.overlay(session.runtimeMeasurements, captureID: id)
      await session.cancel()
      self?.overlay(session.runtimeMeasurements, captureID: id)
      await self?.drainProcessingUpdates(id)
      self?.overlay(session.runtimeMeasurements, captureID: id)
    }
    capture.processingSessionCancellationTask = task
    self.capture = capture
    await task.value
  }

  private func failUnsafeFocusedCancellation(_ id: UUID) async {
    guard let capture, capture.id == id else { return }
    if let noteID = capture.destination?.noteID {
      recoveryAction = .openDestination(noteID)
    }
    await terminate(
      id,
      phase: .failed("Dictation could not be cancelled safely. The text was preserved."),
      cancelEditor: false,
      diagnosticFailure: .persistenceFailure
    )
  }

  private func terminate(
    _ id: UUID,
    phase: DictationPhase,
    cancelEditor: Bool,
    deleteHistory: Bool = false,
    outcome: DictationTerminalOutcome? = nil,
    diagnosticFailure: DictationRuntimeMeasurements.Failure? = nil,
    failureStage: DictationPipelineStage? = nil,
    failureProvenance: DictationFailureProvenance? = nil
  ) async {
    guard var capture, capture.id == id, !capture.isTerminating else { return }
    capture.isTerminating = true
    self.capture = capture
    if cancelEditor { rollbackEditor(id) }
    var terminalPhase = phase
    var terminalOutcome = outcome
    var terminalDiagnosticFailure = diagnosticFailure
    var terminalFailureStage = failureStage
    var terminalFailureProvenance = failureProvenance
    if deleteHistory, !(await historyController.deleteTranscript(id)) {
      let message = "Dictation cancellation could not remove its History transcript."
      recoveryAction = .openHistory
      terminalPhase = .failed(message)
      terminalOutcome = .failed(message)
      terminalDiagnosticFailure = .persistenceFailure
      terminalFailureStage = nil
      terminalFailureProvenance = nil
    }
    guard let current = self.capture, current.id == id else { return }
    if let session = current.processingSession {
      overlay(session.runtimeMeasurements, captureID: id)
    }
    if let engine = current.engine {
      overlay(engine.runtimeMeasurements, captureID: id)
    }
    let terminalContext = contextForCapture(
      current,
      failureStage: terminalFailureStage,
      failureProvenance: terminalFailureProvenance
    )
    let resolvedOutcome = terminalOutcome ?? inferredTerminalOutcome(for: terminalPhase)
    if let pendingDictations, pendingDictations.isCheckpointed(id) {
      if case .cancelled = resolvedOutcome,
        current.cancellationOrigin == .shutdown, current.mode == .smartCapture
      {
        await pendingDictations.releaseCheckpoint(id, outcome: nil)
      } else {
        await pendingDictations.releaseCheckpoint(id, outcome: resolvedOutcome)
      }
    }
    resolveMeasurements(
      outcome: resolvedOutcome,
      diagnosticFailure: terminalDiagnosticFailure,
      failureStage: terminalFailureStage,
      captureID: id
    )
    if let engine = current.engine {
      await release(engine)
      overlay(engine.runtimeMeasurements, captureID: id)
    }
    guard self.capture?.id == id else { return }
    self.capture = nil
    if !current.cancelRequested {
      levelObserver?(0)
    }
    completeShortcutSession(id)
    publishTerminal(
      phase: terminalPhase,
      outcome: resolvedOutcome,
      context: terminalContext
    )
  }

  private func release(_ engine: any SpeechEngine) async {
    await engine.cancel()
    await engine.releaseResources()
  }

  private func continueCapture(_ id: UUID) async -> Bool {
    guard let capture, capture.id == id, !capture.isTerminating else { return false }
    guard capture.sourceFailureTask == nil else { return false }
    guard capture.cancelRequested else { return true }
    await completeCancellation(id)
    return false
  }

  private func finishStarting(_ id: UUID) -> Capture? {
    guard var capture, capture.id == id else { return nil }
    capture.isStarting = false
    self.capture = capture
    return capture
  }

  private func handleStartupFailure(_ id: UUID, error: Error) async {
    if let processing {
      overlay(processing.runtimeMeasurements(for: id), captureID: id)
    }
    if let engine = capture?.engine {
      overlay(engine.runtimeMeasurements, captureID: id)
    }
    if let failure = startupFailure(for: error) {
      recordFailureIfMissing(failure, captureID: id)
    }
    guard let current = finishStarting(id) else { return }
    if current.cancelRequested {
      await completeCancellation(id)
      return
    }
    if current.holdAccepted {
      await terminate(
        id,
        phase: .failed(message(for: error)),
        cancelEditor: current.mode == .focused,
        failureStage: .capture
      )
    } else {
      guard var active = capture, active.id == id else { return }
      active.deferredStartupFailureMessage = message(for: error)
      let physicalReleaseAccepted = active.physicalReleaseReceipt?.isShort == false
      capture = active
      if physicalReleaseAccepted {
        acceptArmedShortcut(id)
      }
    }
  }

  private func completeDeferredStartupFailure(
    _ id: UUID,
    message: String,
    cancelEditor: Bool
  ) async {
    guard let current = capture, current.id == id, !current.cancelRequested else { return }
    if let engine = current.engine {
      overlay(engine.runtimeMeasurements, captureID: id)
      await release(engine)
      overlay(engine.runtimeMeasurements, captureID: id)
    }
    guard var active = capture, active.id == id else { return }
    active.engine = nil
    capture = active
    guard !Task.isCancelled, !active.cancelRequested else { return }
    clearPreviousPresentation()
    await terminate(
      id,
      phase: .failed(message),
      cancelEditor: cancelEditor,
      failureStage: .capture
    )
  }

  private func setStarting(_ id: UUID, _ isStarting: Bool) {
    guard var capture, capture.id == id else { return }
    capture.isStarting = isStarting
    self.capture = capture
  }

  private func rollbackEditor(_ id: UUID) {
    guard var capture, capture.id == id, !capture.editorCancelled else { return }
    focusedDictationDidFail?(id)
    if let receipt = capture.focusedCommitReceipt {
      capture.focusedEditorRollbackSucceeded = capture.editor.map { editor in
        #if !FLECK_APPLE_DICTATION_ONLY
          if let receiptHistory {
            return receiptHistory.rollbackFocused(editor: editor, receipt: receipt)
          }
        #endif
        return editor.rollbackCommittedFocusedDictation(receipt)
      } ?? false
    } else {
      capture.editor?.cancelFocusedDictation()
      capture.focusedEditorRollbackSucceeded = true
    }
    capture.editorCancelled = true
    self.capture = capture
  }

  private func compensateFocusedPersistence(_ id: UUID) async -> Bool {
    guard let current = capture, current.id == id else { return false }
    guard let receipt = current.focusedPersistenceReceipt else { return true }
    guard !current.focusedPersistenceCompensated else { return true }
    guard current.focusedEditorRollbackSucceeded else { return false }
    let compensated = await saver.compensateFocusedDictationSave(receipt)
    if compensated {
      recordMeasurement(.compensationCompleted, at: clock.now(), captureID: id)
    } else {
      focusedDictationDidFail?(id)
    }
    guard var latest = capture, latest.id == id else { return false }
    latest.focusedPersistenceCompensated = compensated
    capture = latest
    return compensated
  }

  private func setFocusedCommitReceipt(
    _ receipt: FocusedDictationCommitReceipt,
    captureID: UUID
  ) {
    guard var capture, capture.id == captureID else { return }
    capture.focusedCommitReceipt = receipt
    self.capture = capture
  }

  private func setFocusedPersistenceReceipt(
    _ receipt: FocusedDictationPersistenceReceipt,
    captureID: UUID
  ) {
    guard var capture, capture.id == captureID else { return }
    capture.focusedPersistenceReceipt = receipt
    self.capture = capture
  }

  private func setPipelineStage(
    _ stage: DictationPipelineStage,
    captureID: UUID
  ) {
    guard var capture, capture.id == captureID else { return }
    capture.pipelineStage = stage
    self.capture = capture
  }

  private func setCleanupOutcome(
    _ cleanupOutcome: DictationCleanupOutcome,
    captureID: UUID
  ) {
    guard var capture, capture.id == captureID else { return }
    capture.cleanupOutcome = cleanupOutcome
    self.capture = capture
  }

  private func setCleanupFallbackProvenance(
    _ provenance: DictationCleanupFallbackProvenance?,
    captureID: UUID
  ) {
    guard var capture, capture.id == captureID else { return }
    capture.cleanupFallbackProvenance = provenance
    self.capture = capture
  }

  private func publishSaveContext(captureID: UUID) {
    guard var capture, capture.id == captureID, !capture.isTerminating else { return }
    capture.pipelineStage = .save
    self.capture = capture
    eventObserver?(DictationCoordinatorEvent(
      phase: phase,
      terminal: nil,
      context: contextForCapture(capture)
    ))
  }

  private func finalizeFocusedCommit(_ id: UUID) {
    guard let capture, capture.id == id,
      let receipt = capture.focusedCommitReceipt
    else { return }
    capture.editor?.finalizeCommittedFocusedDictation(receipt)
  }

  private func isActive(_ id: UUID) -> Bool {
    guard let capture, capture.id == id else { return false }
    return !capture.cancelRequested && !capture.isTerminating
  }

  private func isCancellationRequested(_ id: UUID) -> Bool {
    capture?.id == id && capture?.cancelRequested == true
  }

  private func nonempty(_ text: String?) -> String? {
    guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return text
  }

  private func saveSingleSmartCapture(
    text: String, id: UUID, destinationID: UUID?
  ) async throws -> DictationInsertionReceipt {
    if replayingPendingDictationID == id || pendingDictations?.isCheckpointed(id) == true {
      return try await saver.saveDeferredSmartCapture(
        text: text, captureID: id, destinationID: destinationID
      )
    }
    return try await saver.saveSmartCapture(text: text, captureID: id, destinationID: destinationID)
  }

  private func recoverUntranscribedRecording(
    _ recording: UntranscribedDictationRecording, captureID: UUID
  ) async {
    guard let capture, capture.id == captureID else { return }
    if replayingPendingDictationID == captureID {
      await terminate(captureID, phase: .idle, cancelEditor: false)
      return
    }
    if let pendingDictations, pendingDictations.isCheckpointed(captureID) {
      await pendingDictations.releaseCheckpoint(captureID, outcome: nil)
      await terminate(captureID, phase: .idle, cancelEditor: capture.mode == .focused)
      return
    }
    if let pendingDictations,
      await pendingDictations.persist(
        recording, id: captureID, capturedAt: capture.startedAt,
        automaticallyFiles: capture.mode == .smartCapture
      )
    {
      await terminate(
        captureID,
        phase: .idle,
        cancelEditor: capture.mode == .focused,
        failureStage: .capture
      )
      return
    }
    let record = DictationHistoryRecord(
      id: captureID,
      mode: capture.mode,
      engine: capture.selectedEngine,
      startedAt: capture.startedAt,
      completedAt: Date(),
      rawTranscript: "",
      cleanupOutcome: .failed,
      insertionOutcome: .unsaved
    )
    historyController.recoverRecording(recording, as: record)
    recoveryAction = .openHistory
    let message = pendingDictations == nil
      ? "Transcription did not finish. Export or delete the recording in Dictation History before dictating again."
      : "Fleck could not save the recording to disk. Export it from Dictation History before quitting."
    await terminate(captureID, phase: .failed(message), cancelEditor: capture.mode == .focused, failureStage: .capture)
  }

  func replayPendingDictation(
    id: UUID, audioDuration: Duration
  ) async -> PendingDictationReplayResult {
    await waitForPendingNoteClean()
    await waitForPostSaveAdviceToSettle()
    guard !isShuttingDown, canConfigureShortcut, historyController.temporaryRecoveryRecord == nil,
      pendingRecognitionRetry == nil,
      recoveryAction == nil || recoveryAction == .undo
        || replayUnsavedCaptureID != nil && replayUnsavedCaptureID == copyableTranscriptCaptureID
    else {
      return .notStarted
    }
    replayingPendingDictationID = id
    defer { replayingPendingDictationID = nil }
    lastTerminalOutcome = nil
    replayAwaitingModel = false
    guard reserveCapture(
      id: id,
      mode: .smartCapture,
      editor: nil,
      destination: nil,
      physicalGesture: .absent,
      selectedEngine: .enhancedLocal,
      clearsPreviousPresentation: false
    ) else { return .notStarted }
    await startReservedCapture(id)
    if capture?.id == id {
      if pendingDictations?.hasUnconsumedReplayAudio == true {
        await cancel()
      } else {
        await finish(stopOrigin: .storedAudio(clock.now(), duration: audioDuration))
      }
      await waitForTerminal()
    }
    if replayAwaitingModel { return .awaitingModel }
    guard let last = lastTerminalOutcome, last.id == id else { return .notStarted }
    return .finished(last.outcome)
  }

  private func deferUnavailableReplay(_ error: Error, id: UUID) async -> Bool {
    guard replayingPendingDictationID == id, error is PendingDictationReplayModelUnavailable
    else { return false }
    guard await continueCapture(id) else { return true }
    replayAwaitingModel = true
    await terminate(id, phase: .idle, cancelEditor: false)
    return true
  }

  private func installRecognitionRecovery(
    _ id: UUID,
    draft: String?,
    retry: DictationRecognitionRetry?
  ) -> String? {
    if replayingPendingDictationID == id {
      retry?.audio.discard()
      return nil
    }
    if let draft {
      copyableTranscript = draft
      copyableTranscriptCaptureID = id
      recoveryAction = .copy
      return "Transcription is incomplete. Copy the draft or dictate again; nothing was saved."
    }
    if let retry, retry.audio.isAvailable, let current = capture, current.id == id {
      pendingRecognitionRetry = (contextForCapture(current, failureStage: .capture), retry)
      return "Transcription did not finish. Try again to recover this recording."
    }
    return nil
  }

  func discardRecognitionRetry() {
    pendingRecognitionRetry?.retry.audio.discard()
    pendingRecognitionRetry = nil
    activeRecognitionRetry?.cancel()
  }

  func retryRecognition(captureID: UUID) async -> Bool {
    guard canConfigureShortcut, let pending = pendingRecognitionRetry,
      pending.context.sessionID == captureID
    else { return false }
    guard pending.retry.audio.isAvailable else {
      discardRecognitionRetry()
      return false
    }
    guard pending.retry.canStart else { return true }
    pendingRecognitionRetry = nil
    recoveryOperationInFlight = true
    let task = Task { @MainActor in try await pending.retry.run() }
    activeRecognitionRetry = task
    let text = try? await task.value
    activeRecognitionRetry = nil
    recoveryOperationInFlight = false
    guard !task.isCancelled else { return true }
    if let text = nonempty(text) {
      copyableTranscript = text
      copyableTranscriptCaptureID = captureID
      recoveryAction = .copy
      phase = .failed("Recovered transcription. Copy the text; nothing was saved.")
    } else {
      phase = .failed("Could not recover this recording. Nothing was saved.")
    }
    eventObserver?(.init(phase: phase, terminal: nil, context: pending.context))
    return true
  }

  private func beginNoteClean(
    _ id: UUID,
    receipt: DictationInsertionReceipt,
    rawText: String,
    dictatedText: String,
    heardText: String,
    protectedForms: [String],
    destinationTitle: String?,
    savesHistory: Bool,
    ownsPresentation: Bool,
    eligible: Bool,
    afterwards: @escaping @MainActor (DictationInsertionReceipt) -> Void
  ) -> Bool {
    let noteCleaner = self.noteCleaner
    guard eligible, nonempty(rawText) != nil,
      !ownsPresentation || (recoveryReceipt == receipt && recoveryAction == .undo)
    else {
      if noteCleaner != nil { reportNoteClean(id, replaced: false, reason: .unsupported, since: clock.now()) }
      return false
    }
    let request = NoteCleanupRequest(
      rawText: rawText, protectedForms: protectedForms, destinationTitle: destinationTitle,
      dictatedText: dictatedText
    )
    let rulesWording = noteCleaner == nil
      ? FiledCaptureWording.finalText(rawText, request: request, heard: heardText)
      : rawText
    guard noteCleaner != nil || rulesWording != rawText else { return false }
    if !ownsPresentation, pendingNoteClean?.ownsPresentation == true {
      reportNoteClean(id, replaced: false, reason: .superseded, since: clock.now())
      return false
    }
    finishNoteClean(reason: .superseded)
    let startedAt = clock.now()
    let timeout = noteCleanTimeout
    let task = Task { @MainActor [weak self] in
      var decision: NoteCleanupDecision?
      var failure: NoteCleanOutcome.Reason?
      do {
        if let noteCleaner {
          decision = try await runWithinDictationDeadline(after: timeout) {
            let outcome = try await noteCleaner.clean(request)
            if case .accepted(let text) = outcome {
              return .accepted(FiledCaptureWording.finalText(text, request: request, heard: heardText))
            }
            let rules = FiledCaptureWording.finalText(rawText, request: request, heard: heardText)
            return rules == rawText ? outcome : .accepted(rules)
          }
        } else {
          decision = .accepted(rulesWording)
        }
      } catch is CancellationError {
        return
      } catch DictationDeadlineExceeded.expired {
        failure = .timeout
      } catch {
        failure = .error
      }
      guard !Task.isCancelled, let self else { return }
      await self.completeNoteClean(id, decision: decision, failure: failure)
    }
    pendingNoteClean = PendingNoteClean(
      captureID: id,
      receipt: receipt,
      rawText: rawText,
      startedAt: startedAt,
      savesHistory: savesHistory,
      ownsPresentation: ownsPresentation,
      task: task,
      afterwards: afterwards
    )
    return true
  }

  private func waitForPendingNoteClean() async {
    while pendingNoteClean != nil {
      await withCheckedContinuation { noteCleanWaiters.append($0) }
    }
  }

  private func resumeNoteCleanWaiters() {
    let waiters = noteCleanWaiters
    noteCleanWaiters = []
    for waiter in waiters { waiter.resume() }
  }

  /// A parked capture replays the moment the previous one returns from its save, but that capture's
  /// note clean and post-save advice are still deciding. Reserving presentation cancels them, so the
  /// saved capture loses the move and Undo it was about to get; let the advice settle first.
  private func waitForPostSaveAdviceToSettle() async {
    guard automaticallyMovesInboxAdvice else { return }
    guard !postSaveAdviceCaptures.isEmpty || inboxAdviceTask != nil else { return }
    let startedAt = clock.now()
    while !postSaveAdviceCaptures.isEmpty {
      await withCheckedContinuation { postSaveAdviceWaiters.append($0) }
    }
    if let task = inboxAdviceTask { await task.value }
    reportInboxAdvice(
      stage: "replay", result: "settled", reason: InboxAdviceReason.none.rawValue,
      candidates: nil, since: startedAt
    )
  }

  private func resumePostSaveAdviceWaiters() {
    let waiters = postSaveAdviceWaiters
    postSaveAdviceWaiters = []
    for waiter in waiters { waiter.resume() }
  }

  private static let noteCleanLogger = Logger(subsystem: "com.harryjin.fleck", category: "NoteClean")

  private func reportNoteClean(
    _ id: UUID,
    replaced: Bool,
    reason: NoteCleanOutcome.Reason,
    since startedAt: ContinuousClock.Instant
  ) {
    let elapsed = startedAt.duration(to: clock.now())
    let milliseconds = max(0, Int(elapsed.components.seconds) * 1_000
      + Int(elapsed.components.attoseconds / 1_000_000_000_000_000))
    let outcome = NoteCleanOutcome(
      captureID: id, replaced: replaced, reason: reason, milliseconds: milliseconds
    )
    Self.noteCleanLogger.notice(
      "note-clean outcome=\(replaced ? "replaced" : "kept-raw", privacy: .public) reason=\(reason.rawValue, privacy: .public) ms=\(milliseconds, privacy: .public)"
    )
    #if DEBUG
      if ProcessInfo.processInfo.environment["FLECK_DEBUG_CLEANUP_TIMING"] == "1" {
        print(outcome.line)
      }
    #endif
    noteCleanObserver?(outcome)
  }

  @discardableResult
  private func finishNoteClean(
    reason: NoteCleanOutcome.Reason,
    replaced: Bool = false,
    cancelsTask: Bool = true
  ) -> PendingNoteClean? {
    guard let pending = pendingNoteClean else { return nil }
    if pending.isSwapping {
      pendingNoteClean?.supersededDuringSwap = true
      return pending
    }
    pendingNoteClean = nil
    if cancelsTask { pending.task?.cancel() }
    reportNoteClean(pending.captureID, replaced: replaced, reason: reason, since: pending.startedAt)
    return pending
  }

  private func completeNoteClean(
    _ id: UUID,
    decision: NoteCleanupDecision?,
    failure: NoteCleanOutcome.Reason?
  ) async {
    guard let pending = pendingNoteClean, pending.captureID == id else { return }
    postSaveAdviceCaptures.insert(id)
    defer {
      postSaveAdviceCaptures.remove(id)
      resumePostSaveAdviceWaiters()
    }
    func keepRaw(_ reason: NoteCleanOutcome.Reason) {
      finishNoteClean(reason: reason, cancelsTask: false)
      guard pending.ownsPresentation else {
        return reportInboxAdviceSuppression(.notPresenting, since: pending.startedAt)
      }
      guard let receipt = recoveryReceipt, receipt.captureID == id else {
        return reportInboxAdviceSuppression(.receiptChanged, since: pending.startedAt)
      }
      pending.afterwards(receipt)
    }
    if let failure { return keepRaw(failure) }
    let cleaned: String
    switch decision {
    case .accepted(let text):
      cleaned = text
    case .helperCold:
      return keepRaw(.cold)
    case .rejected, nil:
      return keepRaw(.rejected)
    }
    guard nonempty(cleaned) != nil else { return keepRaw(.rejected) }
    guard cleaned != pending.rawText else { return keepRaw(.identical) }
    guard capture == nil, shortcutID == nil, !recoveryOperationInFlight,
      let receipt = pending.ownsPresentation ? recoveryReceipt : pending.receipt,
      receipt.captureID == id, receipt.filing == nil,
      !pending.ownsPresentation || recoveryAction == .undo
    else { return keepRaw(.superseded) }

    pendingNoteClean?.isSwapping = true
    noteCleanSwapInFlight = true
    let replaced = await saver.replaceSmartCapture(
      receipt, replacing: pending.rawText, with: cleaned
    )
    noteCleanSwapInFlight = false
    let superseded = pendingNoteClean?.captureID != id
      || pendingNoteClean?.supersededDuringSwap == true
    if pendingNoteClean?.captureID == id { pendingNoteClean?.isSwapping = false }
    guard let replaced else {
      let reason: NoteCleanOutcome.Reason = superseded ? .superseded : .edited
      guard pendingNoteClean?.captureID == id else {
        return reportNoteClean(id, replaced: false, reason: reason, since: pending.startedAt)
      }
      return keepRaw(reason)
    }

    let priorRecord = latestHistoryRecord(id)
      ?? pendingRoutingAmbiguity.flatMap { $0.record.id == id ? $0.record : nil }
    if pendingNoteClean?.captureID == id { pendingNoteClean = nil }
    if !superseded, pending.ownsPresentation {
      adoptNoteCleanReceipt(replaced, cleanedTranscript: cleaned, outcome: .cleaned)
    }
    if pending.savesHistory, var record = priorRecord {
      record.cleanedTranscript = cleaned
      record.cleanupOutcome = .cleaned
      _ = await historyController.save(record)
    }
    reportNoteClean(id, replaced: true, reason: .accepted, since: pending.startedAt)
    guard !superseded, pendingNoteClean == nil else {
      return reportInboxAdviceSuppression(.stale, since: pending.startedAt)
    }
    guard pending.ownsPresentation else {
      return reportInboxAdviceSuppression(.notPresenting, since: pending.startedAt)
    }
    guard capture == nil, shortcutID == nil else {
      return reportInboxAdviceSuppression(.captureActive, since: pending.startedAt)
    }
    guard !recoveryOperationInFlight else {
      return reportInboxAdviceSuppression(.recoveryActive, since: pending.startedAt)
    }
    guard !adviceMoveInFlight else {
      return reportInboxAdviceSuppression(.moveInFlight, since: pending.startedAt)
    }
    guard recoveryReceipt == replaced else {
      return reportInboxAdviceSuppression(.receiptChanged, since: pending.startedAt)
    }
    guard recoveryAction == .undo else {
      return reportInboxAdviceSuppression(.notUndo, since: pending.startedAt)
    }
    pending.afterwards(replaced)
  }

  private func latestHistoryRecord(_ id: UUID) -> DictationHistoryRecord? {
    historyController.records.first { $0.id == id }
  }

  private func adoptNoteCleanReceipt(
    _ receipt: DictationInsertionReceipt,
    cleanedTranscript: String?,
    outcome: DictationCleanupOutcome?
  ) {
    func adopting(_ pending: PendingRoutingAmbiguity?) -> PendingRoutingAmbiguity? {
      guard var ambiguity = pending, ambiguity.receipt.captureID == receipt.captureID else {
        return pending
      }
      ambiguity.receipt = receipt
      if ambiguity.filedTranscript == nil {
        ambiguity.filedTranscript = ambiguity.record.cleanedTranscript ?? ambiguity.record.rawTranscript
      }
      ambiguity.record.cleanedTranscript = cleanedTranscript
      if let outcome { ambiguity.record.cleanupOutcome = outcome }
      return ambiguity
    }
    recoveryReceipt = receipt
    pendingRoutingAmbiguity = adopting(pendingRoutingAmbiguity)
    if var active = capture, let previous = active.previousPresentation,
      previous.recoveryReceipt?.captureID == receipt.captureID
    {
      active.previousPresentation = PreviousPresentation(
        copyableTranscript: previous.copyableTranscript,
        copyableTranscriptCaptureID: previous.copyableTranscriptCaptureID,
        recoveryReceipt: receipt,
        recoveryAction: previous.recoveryAction,
        pendingRoutingAmbiguity: adopting(previous.pendingRoutingAmbiguity),
        routingAmbiguity: previous.routingAmbiguity
      )
      capture = active
    }
  }

  func performRecoveryAction() async -> DictationRecoveryResult? {
    guard canConfigureShortcut, !adviceMoveInFlight, let action = recoveryAction else { return nil }
    recoveryOperationInFlight = true
    recoveryAction = nil
    defer { recoveryOperationInFlight = false }
    switch action {
    case .undo:
      cancelInboxAdvice()
      guard let receipt = recoveryReceipt else { return nil }
      if let move = automaticAdviceMove, move.captureID == receipt.captureID {
        return await undoAutomaticAdviceMove(move, receipt: receipt)
      }
      #if !FLECK_APPLE_DICTATION_ONLY
        if let history = receiptHistory,
          history.canHandleRecoveryUndo(captureID: receipt.captureID)
        {
          let result = await history.performRecoveryUndo(captureID: receipt.captureID)
          switch result {
          case .completed:
            return .completed
          case .openHistory:
            recoveryAction = .openHistory
            return .openHistory
          case .openDestination(let noteID):
            recoveryAction = .openDestination(noteID)
            return .openDestination(noteID)
          case .refused:
            if case .openDestination(let noteID)? = recoveryAction {
              return .openDestination(noteID)
            }
            recoveryAction = .undo
            return nil
          }
        }
      #endif
      finishNoteClean(reason: .undone)
      localCorrections.remove(receipt.captureID)
      if await saver.undoSmartCapture(receipt) {
        if let filedCapture, filedCapture.id == receipt.captureID { onFilingUndone?(filedCapture.id, filedCapture.text) }
        recordMeasurement(.compensationCompleted, at: clock.now(), captureID: receipt.captureID)
        recoveryReceipt = nil
        copyableTranscript = nil
        copyableTranscriptCaptureID = nil
        clearRoutingAmbiguity(captureID: receipt.captureID)
        guard await historyController.deleteTranscript(receipt.captureID) else {
          recoveryAction = .openHistory
          return .openHistory
        }
        return .completed
      }
      recoveryAction = .openDestination(receipt.noteID)
      return .openDestination(receipt.noteID)
    case .copy:
      guard let copyableTranscript else { return nil }
      return .copy(copyableTranscript)
    case .openHistory:
      return .openHistory
    case .openDestination(let noteID):
      return .openDestination(noteID)
    }
  }

  func prepareReceiptUndo(captureID: UUID) {
    if pendingNoteClean?.captureID == captureID {
      finishNoteClean(reason: .undone)
    }
    if pendingRoutingAmbiguity?.ambiguity.captureID == captureID {
      cancelInboxAdvice()
    }
  }

  func completeReceiptUndo(captureID: UUID) {
    recordMeasurement(.compensationCompleted, at: clock.now(), captureID: captureID)
    localCorrections.remove(captureID)
    if let filedCapture, filedCapture.id == captureID {
      onFilingUndone?(filedCapture.id, filedCapture.text)
      self.filedCapture = nil
    }
    clearRoutingAmbiguity(captureID: captureID)
    if recoveryReceipt?.captureID == captureID {
      recoveryReceipt = nil
      recoveryAction = nil
      copyableTranscript = nil
      copyableTranscriptCaptureID = nil
    }
  }

  func failReceiptUndo(captureID: UUID, noteID: UUID) {
    if recoveryReceipt?.captureID == captureID {
      recoveryAction = .openDestination(noteID)
    }
  }

  func markReceiptHistoryFailure() {
    recoveryAction = .openHistory
  }

  func restoreReceiptRecoveryState(
    captureID: UUID,
    noteID: UUID,
    insertedSuffix: String,
    filing: DictationFilingCommit?
  ) {
    guard capture == nil, shortcutID == nil, !recoveryOperationInFlight, !adviceMoveInFlight
    else { return }
    recoveryReceipt = DictationInsertionReceipt(
      captureID: captureID,
      noteID: noteID,
      insertedSuffix: insertedSuffix,
      filing: filing
    )
    recoveryAction = .undo
    copyableTranscript = nil
    copyableTranscriptCaptureID = nil
  }

  private func undoAutomaticAdviceMove(
    _ move: AutomaticAdviceMove,
    receipt: DictationInsertionReceipt
  ) async -> DictationRecoveryResult? {
    automaticAdviceMove = nil
    var restoredReceipt = receipt
    if receipt.noteID != move.inboxID {
      guard let movedBack = await saver.moveSmartCapture(receipt, to: move.inboxID),
        movedBack.captureID == move.captureID,
        movedBack.noteID == move.inboxID,
        receipt.filing == nil || movedBack.filing != nil
      else {
        automaticAdviceMove = move
        recoveryAction = .undo
        return nil
      }
      recordMeasurement(.ambiguityMoved, at: clock.now(), captureID: move.captureID)
      restoredReceipt = movedBack
    }
    var record = move.preMoveRecord
    record.destination = move.inboxDestination
    record.requiresInboxReview = true
    let historyIsDurable = move.savesHistory ? await historyController.save(record) : true
    guard historyIsDurable else {
      recoveryReceipt = restoredReceipt
      recoveryAction = .openHistory
      return .openHistory
    }
    let restored = PendingRoutingAmbiguity(
      ambiguity: move.ambiguity,
      receipt: restoredReceipt,
      record: record,
      inboxID: move.inboxID,
      savesHistory: move.savesHistory,
      reviewText: move.reviewText
    )
    recoveryReceipt = restoredReceipt
    recoveryAction = .undo
    pendingRoutingAmbiguity = restored
    routingAmbiguity = move.ambiguity
    copyableTranscript = nil
    copyableTranscriptCaptureID = nil
    setPhase(.saved(move.inboxDestination))
    inboxAdviceObserver?()
    return nil
  }

  var inboxDestinationReview: (ambiguity: DictationRoutingAmbiguity, inboxID: UUID)? {
    inboxDestinationSnapshot(prioritizingAdvice: false)
  }

  func inboxDestinationMenuSnapshot() -> (
    ambiguity: DictationRoutingAmbiguity, inboxID: UUID, currentDestinationID: UUID
  )? {
    if let review = inboxDestinationSnapshot(prioritizingAdvice: true) {
      return (review.ambiguity, review.inboxID, review.inboxID)
    }
    guard canConfigureShortcut, let pending = pendingRoutingAmbiguity,
      pending.receipt == recoveryReceipt, pending.receipt.noteID != pending.inboxID,
      pending.savesHistory, let destination = pending.record.destination,
      destination.noteID == pending.receipt.noteID
    else { return nil }
    let retry = DictationRoutingAmbiguity(
      captureID: pending.receipt.captureID,
      choices: [.init(destination: destination, contextHint: "")]
    )
    return (retry, pending.inboxID, destination.noteID)
  }

  private func inboxDestinationSnapshot(
    prioritizingAdvice: Bool
  ) -> (ambiguity: DictationRoutingAmbiguity, inboxID: UUID)? {
    guard canConfigureShortcut, let pending = pendingRoutingAmbiguity,
      pending.receipt == recoveryReceipt, pending.receipt.noteID == pending.inboxID
    else { return nil }
    let destinations = saver.activeDestinations()
    guard let inbox = destinations.first(where: { $0.destination.noteID == pending.inboxID })
    else { return nil }
    guard prioritizingAdvice, let advice = pending.advisory,
      Self.inboxAdviceIsCurrent(advice, inbox: inbox, destinations: destinations),
      let selected = pending.ambiguity.choices.first(where: { $0.destination.noteID == advice.noteID })
    else { return (pending.ambiguity, pending.inboxID) }
    let choices = [selected] + pending.ambiguity.choices.filter { $0.destination.noteID != advice.noteID }
    return (.init(captureID: pending.ambiguity.captureID, choices: choices), pending.inboxID)
  }

  private static func inboxAdviceIsCurrent(
    _ advice: InboxAdvice,
    inbox: DictationRoutingCandidate,
    destinations: [DictationRoutingCandidate]
  ) -> Bool {
    advice.inboxRevision == inbox.contentRevision && advice.candidates.allSatisfy { candidate in
      destinations.contains {
        $0.destination == candidate.destination && $0.contentRevision == candidate.contentRevision
      }
    }
  }

  private enum InboxAdviceReason: String {
    case none = "-"
    case noAdvisor = "no-advisor"
    case notReady = "not-ready"
    case noReview = "no-review"
    case reviewOwned = "review-owned"
    case receiptChanged = "receipt-changed"
    case notInbox = "not-inbox"
    case transcriptUnusable = "transcript-unusable"
    case noInbox = "no-inbox"
    case noChoices = "no-choices"
    case noCandidates = "no-candidates"
    case deadlineExpired = "deadline"
    case stale = "stale"
    case noAnswer = "no-answer"
    case cancelled = "cancelled"
    case notPresenting = "not-presenting"
    case notUndo = "not-undo"
    case advisoryOnly = "advisory-only"
    case reviewOpen = "review-open"
    case moveInFlight = "move-in-flight"
    case recoveryActive = "recovery-active"
    case noteCleanActive = "note-clean-active"
    case captureActive = "capture-active"
    case replayActive = "replay-active"
    case filing = "filing"
    case reviewText = "review-text"
    case singleOption = "single-option"
    case noCue = "no-cue"
    case cueMismatch = "cue-mismatch"
    case lexicalSupport = "lexical-support"
    case noLexicalSupport = "no-lexical-support"
    case competingNote = "competing-note"
    case multipleTopics = "multiple-topics"
    case noDestination = "no-destination"
    case writeFailed = "write-failed"
  }

  private enum AutomaticAdviceMoveDecision {
    case allowed(InboxAdviceReason)
    case refused(InboxAdviceReason)
  }

  private static let inboxAdviceLogger = Logger(
    subsystem: "com.harryjin.fleck", category: "InboxAdvice"
  )

  private func reportInboxAdvice(
    stage: String,
    result: String,
    reason: String,
    candidates: Int?,
    since startedAt: ContinuousClock.Instant
  ) {
    let elapsed = startedAt.duration(to: clock.now())
    let milliseconds = max(0, Int(elapsed.components.seconds) * 1_000
      + Int(elapsed.components.attoseconds / 1_000_000_000_000_000))
    let count = candidates.map { String($0) } ?? "-"
    Self.inboxAdviceLogger.notice(
      "inbox-advice stage=\(stage, privacy: .public) result=\(result, privacy: .public) reason=\(reason, privacy: .public) candidates=\(count, privacy: .public) ms=\(milliseconds, privacy: .public)"
    )
  }

  private func reportInboxAdviceAdmission(
    _ reason: InboxAdviceReason,
    candidates: Int?,
    since startedAt: ContinuousClock.Instant
  ) {
    reportInboxAdvice(
      stage: "admission", result: "skipped", reason: reason.rawValue,
      candidates: candidates, since: startedAt
    )
  }

  private func reportInboxAdviceDrop(
    _ reason: InboxAdviceReason,
    candidates: Int,
    since startedAt: ContinuousClock.Instant
  ) {
    reportInboxAdvice(
      stage: "result", result: "dropped", reason: reason.rawValue,
      candidates: candidates, since: startedAt
    )
  }

  private func reportInboxAdviceSuppression(
    _ reason: InboxAdviceReason,
    since startedAt: ContinuousClock.Instant
  ) {
    reportInboxAdvice(
      stage: "callback", result: "suppressed", reason: reason.rawValue,
      candidates: nil, since: startedAt
    )
  }

  private func beginInboxAdvice(
    receipt: DictationInsertionReceipt,
    transcript: String,
    suggested: [DictationRoutingChoice],
    evidenceCandidates: [DictationRoutingCandidate],
    vocabularySwaps: [VocabularySwap]
  ) {
    let startedAt = clock.now()
    guard let inboxAdvisor else {
      return reportInboxAdviceAdmission(.noAdvisor, candidates: nil, since: startedAt)
    }
    guard canConfigureShortcut else {
      return reportInboxAdviceAdmission(.notReady, candidates: nil, since: startedAt)
    }
    guard let pending = pendingRoutingAmbiguity, pending.receipt == receipt else {
      return reportInboxAdviceAdmission(.noReview, candidates: nil, since: startedAt)
    }
    guard receipt == recoveryReceipt else {
      return reportInboxAdviceAdmission(.receiptChanged, candidates: nil, since: startedAt)
    }
    guard receipt.noteID == pending.inboxID else {
      return reportInboxAdviceAdmission(.notInbox, candidates: nil, since: startedAt)
    }
    guard !transcript.isEmpty, transcript.utf8.count <= 16 * 1_024,
      CleanupLexeme.tokenCount(transcript) <= 80
    else {
      return reportInboxAdviceAdmission(.transcriptUnusable, candidates: nil, since: startedAt)
    }

    let active = saver.activeDestinations()
    guard let inbox = active.first(where: { $0.destination.noteID == pending.inboxID })
    else {
      return reportInboxAdviceAdmission(.noInbox, candidates: nil, since: startedAt)
    }
    var seen = Set<UUID>()
    let candidates = Array(suggested.compactMap { choice -> DictationInboxAdviceCandidate? in
      guard choice.destination.noteID != pending.inboxID,
        pending.ambiguity.choices.contains(where: { $0.destination == choice.destination }),
        let current = active.first(where: { $0.destination == choice.destination }),
        evidenceCandidates.contains(where: {
          $0.destination == current.destination && $0.contentRevision == current.contentRevision
        }),
        seen.insert(choice.destination.noteID).inserted
      else { return nil }
      return .init(
        destination: current.destination,
        contentRevision: current.contentRevision,
        contextHint: DictationRoutingChoice.boundedContextHint(from: choice.contextHint)
      )
    }.prefix(4))
    guard !candidates.isEmpty else {
      return reportInboxAdviceAdmission(.noCandidates, candidates: 0, since: startedAt)
    }
    reportInboxAdvice(
      stage: "admission", result: "started", reason: InboxAdviceReason.none.rawValue,
      candidates: candidates.count, since: startedAt
    )
    let deadline = clock.now().advanced(
      by: automaticallyMovesInboxAdvice ? automaticInboxAdviceBudget : inboxAdviceBudget
    )
    let eligible = active.filter { $0.destination.noteID != pending.inboxID }
    let spoken = vocabularySwaps.isEmpty
      ? transcript
      : VocabularySwap.spokenText(of: transcript, swaps: vocabularySwaps)
    let inspectImplicit = automaticallyMovesInboxAdvice && automaticallyMovesImplicitInboxAdvice && candidates.count > 1
      && SpokenTopicRouting(spoken, candidates: eligible).unresolvedForCueShortlist() == nil
    let lexicalGuard = inboxAdviceLexicalGuard
    let clock = clock
    inboxAdviceRevision &+= 1
    let revision = inboxAdviceRevision
    inboxAdviceTask = Task { @MainActor [weak self] in
      defer {
        if self?.inboxAdviceRevision == revision {
          self?.inboxAdviceTask = nil
        }
        self?.resumePostSaveAdviceWaiters()
      }
      let noteID = try? await runWithinDictationDeadline(deadline, clock: clock) {
        await inboxAdvisor.suggest(transcript: transcript, candidates: candidates, deadline: deadline)
      }
      let adviceArrivedInTime = clock.now() < deadline
      let lexicalVerdict: InboxAdviceLexicalGuard.Verdict?
      if inspectImplicit, adviceArrivedInTime,
        let noteID, candidates.contains(where: { $0.destination.noteID == noteID })
      {
        lexicalVerdict = try? await runWithinDictationDeadline(deadline, clock: clock) {
          await lexicalGuard.evaluate(
            noteID: noteID, spoken: spoken, transcript: transcript, candidates: eligible
          )
        }
      } else {
        lexicalVerdict = nil
      }
      guard !Task.isCancelled else {
        self?.reportInboxAdviceDrop(
          .cancelled, candidates: candidates.count, since: startedAt
        )
        return
      }
      guard let self else { return }
      guard self.inboxAdviceRevision == revision else {
        return self.reportInboxAdviceDrop(.stale, candidates: candidates.count, since: startedAt)
      }
      guard adviceArrivedInTime else {
        return self.reportInboxAdviceDrop(
          .deadlineExpired, candidates: candidates.count, since: startedAt
        )
      }
      guard let noteID, candidates.contains(where: { $0.destination.noteID == noteID })
      else {
        return self.reportInboxAdviceDrop(.noAnswer, candidates: candidates.count, since: startedAt)
      }
      guard self.canConfigureShortcut else {
        return self.reportInboxAdviceDrop(.notReady, candidates: candidates.count, since: startedAt)
      }
      guard self.recoveryReceipt == receipt else {
        return self.reportInboxAdviceDrop(
          .receiptChanged, candidates: candidates.count, since: startedAt
        )
      }
      guard self.pendingRoutingAmbiguity?.receipt == receipt else {
        return self.reportInboxAdviceDrop(.noReview, candidates: candidates.count, since: startedAt)
      }
      let advice = InboxAdvice(
        noteID: noteID, inboxRevision: inbox.contentRevision, candidates: candidates
      )
      let current = self.saver.activeDestinations()
      guard let currentInbox = current.first(where: { $0.destination == inbox.destination }),
        Self.inboxAdviceIsCurrent(advice, inbox: currentInbox, destinations: current),
        let pending = self.pendingRoutingAmbiguity, pending.receipt == receipt
      else {
        return self.reportInboxAdviceDrop(.stale, candidates: candidates.count, since: startedAt)
      }
      switch self.automaticAdviceMoveDecision(
        advice: advice, pending: pending, spoken: spoken, active: current,
        lexicalVerdict: lexicalVerdict, lexicalCandidates: eligible, deadline: deadline
      ) {
      case .allowed(let reason):
        self.reportInboxAdvice(
          stage: "result", result: "moving", reason: reason.rawValue,
          candidates: candidates.count, since: startedAt
        )
        await self.performAutomaticAdviceMove(
          advice: advice, pending: pending, revision: revision
        )
      case .refused(let reason):
        self.pendingRoutingAmbiguity?.advisory = advice
        self.reportInboxAdvice(
          stage: "result", result: "advisory", reason: reason.rawValue,
          candidates: candidates.count, since: startedAt
        )
        self.inboxAdviceObserver?()
      }
    }
  }

  private func cancelInboxAdvice() {
    inboxAdviceRevision &+= 1
    inboxAdviceTask?.cancel()
    inboxAdviceTask = nil
    pendingRoutingAmbiguity?.advisory = nil
  }

  private func automaticAdviceMoveDecision(
    advice: InboxAdvice,
    pending: PendingRoutingAmbiguity,
    spoken: String,
    active: [DictationRoutingCandidate],
    lexicalVerdict: InboxAdviceLexicalGuard.Verdict?,
    lexicalCandidates: [DictationRoutingCandidate],
    deadline: ContinuousClock.Instant
  ) -> AutomaticAdviceMoveDecision {
    guard automaticallyMovesInboxAdvice else { return .refused(.advisoryOnly) }
    guard clock.now() < deadline else { return .refused(.deadlineExpired) }
    guard !inboxReviewPresented else { return .refused(.reviewOpen) }
    guard !adviceMoveInFlight else { return .refused(.moveInFlight) }
    guard !recoveryOperationInFlight else { return .refused(.recoveryActive) }
    guard !noteCleanSwapInFlight, pendingNoteClean == nil else { return .refused(.noteCleanActive) }
    guard capture == nil, shortcutID == nil else { return .refused(.captureActive) }
    if let replayID = replayingPendingDictationID, replayID != pending.receipt.captureID {
      return .refused(.replayActive)
    }
    guard pending.receipt.filing == nil else { return .refused(.filing) }
    guard pending.reviewText == nil else { return .refused(.reviewText) }
    guard advice.candidates.count > 1 else { return .refused(.singleOption) }
    let eligible = active.filter { $0.destination.noteID != pending.inboxID }
    if let cue = SpokenTopicRouting(spoken, candidates: eligible).unresolvedForCueShortlist() {
      guard cue.hasPayload else { return .refused(.noCue) }
      guard Set(cue.noteIDs) == Set(advice.candidates.map(\.destination.noteID)) else {
        return .refused(.cueMismatch)
      }
      return .allowed(.none)
    }
    switch lexicalVerdict {
    case .supported:
      guard eligible.count == lexicalCandidates.count,
        zip(eligible, lexicalCandidates).allSatisfy({
          $0.0.destination == $0.1.destination && $0.0.contentRevision == $0.1.contentRevision
        })
      else { return .refused(.stale) }
      return .allowed(.lexicalSupport)
    case .competingNote: return .refused(.competingNote)
    case .multipleTopics: return .refused(.multipleTopics)
    case .insufficientSupport: return .refused(.noLexicalSupport)
    case .explicitIntent, nil: return .refused(.noCue)
    }
  }

  private func performAutomaticAdviceMove(
    advice: InboxAdvice,
    pending: PendingRoutingAmbiguity,
    revision: UInt64
  ) async {
    guard let choice = pending.ambiguity.choices.first(where: {
      $0.destination.noteID == advice.noteID
    }), let inbox = saver.activeDestinations().first(where: {
      $0.destination.noteID == pending.inboxID
    }) else {
      reportInboxAdvice(
        stage: "result", result: "move-failed",
        reason: InboxAdviceReason.noDestination.rawValue, candidates: nil, since: clock.now()
      )
      return
    }
    let receipt = pending.receipt
    adviceMoveInFlight = true
    defer { adviceMoveInFlight = false }
    let destinationID = choice.destination.noteID
    let write = Task { @MainActor [weak self] in
      await self?.saver.moveSmartCapture(receipt, to: destinationID)
    }
    guard let movedReceipt = await write.value,
      movedReceipt.captureID == receipt.captureID,
      movedReceipt.noteID == destinationID,
      receipt.filing == nil || movedReceipt.filing != nil
    else {
      reportInboxAdvice(
        stage: "result", result: "move-failed",
        reason: InboxAdviceReason.writeFailed.rawValue, candidates: nil, since: clock.now()
      )
      guard inboxAdviceIsLive(revision), recoveryReceipt == receipt,
        self.pendingRoutingAmbiguity?.receipt == receipt
      else { return }
      pendingRoutingAmbiguity?.advisory = advice
      inboxAdviceObserver?()
      return
    }
    recordMeasurement(.ambiguityMoved, at: clock.now(), captureID: receipt.captureID)
    var record = pending.record
    record.destination = choice.destination
    record.requiresInboxReview = nil
    if let filing = movedReceipt.filing {
      let names = saver.activeDestinations().map(\.destination) + [choice.destination]
        + (record.filedDestinations ?? [])
      record.filedDestinations = filedDestinations(for: filing, names: names)
    }
    automaticAdviceMove = AutomaticAdviceMove(
      captureID: receipt.captureID,
      inboxID: pending.inboxID,
      inboxDestination: inbox.destination,
      preMoveReceipt: receipt,
      preMoveRecord: pending.record,
      ambiguity: pending.ambiguity,
      reviewText: pending.reviewText,
      savesHistory: pending.savesHistory
    )
    adoptAutomaticAdviceReceipt(movedReceipt, replacing: receipt)
    let historyIsDurable = pending.savesHistory ? await historyController.save(record) : true
    let isCurrent = inboxAdviceIsLive(revision)
    if historyIsDurable {
      if pendingRoutingAmbiguity?.receipt == receipt {
        pendingRoutingAmbiguity = nil
        routingAmbiguity = nil
      }
      if isCurrent, capture == nil { setPhase(.saved(choice.destination)) }
      reportInboxAdvice(
        stage: "result", result: "moved", reason: InboxAdviceReason.none.rawValue,
        candidates: nil, since: clock.now()
      )
    } else if var retry = pendingRoutingAmbiguity, retry.receipt == receipt {
      retry.receipt = movedReceipt
      retry.record = record
      retry.advisory = nil
      pendingRoutingAmbiguity = retry
      routingAmbiguity = retry.ambiguity
      recoveryAction = .undo
    }
    inboxAdviceObserver?()
  }

  private func inboxAdviceIsLive(_ revision: UInt64) -> Bool {
    inboxAdviceRevision == revision && !Task.isCancelled
  }

  private func adoptAutomaticAdviceReceipt(
    _ movedReceipt: DictationInsertionReceipt,
    replacing receipt: DictationInsertionReceipt
  ) {
    if recoveryReceipt == receipt {
      recoveryReceipt = movedReceipt
      recoveryAction = .undo
    }
    if var active = capture, let previous = active.previousPresentation,
      previous.recoveryReceipt == receipt
    {
      active.previousPresentation = PreviousPresentation(
        copyableTranscript: previous.copyableTranscript,
        copyableTranscriptCaptureID: previous.copyableTranscriptCaptureID,
        recoveryReceipt: movedReceipt,
        recoveryAction: .undo,
        pendingRoutingAmbiguity: nil,
        routingAmbiguity: nil
      )
      capture = active
    }
  }

  func chooseDestination(
    captureID: UUID,
    noteID: UUID?
  ) async -> DictationDestinationChoiceResult? {
    guard canConfigureShortcut, !adviceMoveInFlight,
      var pending = pendingRoutingAmbiguity,
      pending.ambiguity.captureID == captureID,
      pending.receipt.captureID == captureID,
      recoveryReceipt == pending.receipt
    else { return nil }

    cancelInboxAdvice()
    pending.advisory = nil
    recoveryOperationInFlight = true
    defer { recoveryOperationInFlight = false }

    if pending.receipt.noteID != pending.inboxID {
      guard noteID == pending.receipt.noteID else { return nil }
      return await finishDestinationReview(pending)
    }

    guard let noteID else {
      pending.record.requiresInboxReview = nil
      if pending.savesHistory, !(await historyController.save(pending.record)) {
        return .failed(status: "Inbox saved", message: "This dictation is still saved in Inbox. Could not clear its review status in Dictation History.")
      }
      clearRoutingAmbiguity(captureID: captureID, wakeReplay: false)
      return .completed
    }
    guard let requestedChoice = pending.ambiguity.choices.first(where: {
      $0.destination.noteID == noteID
    }) else { return nil }

    let activeDestinations = saver.activeDestinations()
    let activeChoices = pending.ambiguity.choices.filter { choice in
      activeDestinations.contains { $0.destination == choice.destination }
    }
    if activeChoices != pending.ambiguity.choices {
      pending.ambiguity = .init(captureID: captureID, choices: activeChoices)
      pendingRoutingAmbiguity = pending
      routingAmbiguity = pending.ambiguity
    }

    let currentTitle = pending.record.destination?.title ?? "Inbox"
    let savedSummary = pending.record.cleanupOutcome == .cleaned
      ? "Still saved to \(currentTitle)."
      : "Still saved to \(currentTitle) without cleanup."
    let visibleSavedSummary = pending.record.cleanupOutcome == .cleaned
      ? "\(currentTitle) saved"
      : "\(currentTitle) saved raw"
    guard let choice = activeChoices.first(where: {
      $0.destination == requestedChoice.destination
    }) else {
      let hasAlternative = !activeChoices.isEmpty
      let recovery = hasAlternative
        ? "Choose another note or keep this dictation in Inbox."
        : "Keep this dictation in Inbox or use Undo."
      let visibleRecovery = hasAlternative ? "retry" : "keep/undo"
      return .failed(
        status: "\(visibleSavedSummary) · \(visibleRecovery)",
        message: "\(savedSummary) \(requestedChoice.destination.title) is no longer available. \(recovery)"
      )
    }

    if pending.receipt.noteID != noteID {
      guard let movedReceipt = await saver.moveSmartCapture(
        pending.receipt,
        to: noteID
      ), movedReceipt.captureID == captureID,
        movedReceipt.noteID == noteID,
        pending.receipt.filing == nil || movedReceipt.filing != nil
      else {
        return .failed(
          status: "\(visibleSavedSummary) · retry",
          message: "\(savedSummary) Could not move to \(choice.destination.title). Choose a destination to retry or keep this dictation in Inbox."
        )
      }
      recordMeasurement(.ambiguityMoved, at: clock.now(), captureID: captureID)
      pending.receipt = movedReceipt
      pending.record.destination = choice.destination
      pending.record.requiresInboxReview = nil
      if let filing = movedReceipt.filing {
        let names = saver.activeDestinations().map(\.destination) + [choice.destination]
          + (pending.record.filedDestinations ?? [])
        pending.record.filedDestinations = filedDestinations(for: filing, names: names)
      }
      pendingRoutingAmbiguity = pending
      recoveryReceipt = movedReceipt
      recoveryAction = .undo
      setPhase(.saved(choice.destination))
    }

    return await finishDestinationReview(pending)
  }

  private func finishDestinationReview(
    _ pending: PendingRoutingAmbiguity
  ) async -> DictationDestinationChoiceResult {
    if pending.savesHistory,
      !(await historyController.save(pending.record))
    {
      pendingRoutingAmbiguity = pending
      routingAmbiguity = pending.ambiguity
      let title = pending.record.destination?.title ?? "Inbox"
      let movedSummary = pending.record.cleanupOutcome == .cleaned
        ? "Still saved to \(title)."
        : "Still saved to \(title) without cleanup."
      let visibleMovedSummary = pending.record.cleanupOutcome == .cleaned
        ? "\(title) saved"
        : "\(title) saved raw"
      return .failed(
        status: "\(visibleMovedSummary) · retry",
        message: "\(movedSummary) Dictation History could not be updated. Retry \(title) in Dictation History."
      )
    }
    if pending.savesHistory, historyEnabled(), pending.receipt.noteID != pending.inboxID,
      let destination = saver.activeDestinations().first(where: {
        $0.destination.noteID == pending.receipt.noteID
      })
    {
      var correction = pending.record
      if let reviewText = pending.reviewText {
        correction.rawTranscript = reviewText
        correction.cleanedTranscript = nil
      } else if let filed = pending.filedTranscript {
        correction.cleanedTranscript = filed
      }
      localCorrections.remember(correction, destination: destination, now: clock.now())
    }
    clearRoutingAmbiguity(captureID: pending.receipt.captureID, wakeReplay: false)
    return .completed
  }

  private func clearRoutingAmbiguity(captureID: UUID, wakeReplay: Bool = true) {
    guard pendingRoutingAmbiguity?.ambiguity.captureID == captureID else { return }
    cancelInboxAdvice()
    pendingRoutingAmbiguity = nil
    routingAmbiguity = nil
    if wakeReplay, let pendingDictations, pendingDictations.hasPending {
      Task { @MainActor [weak self] in
        guard let self, !recoveryOperationInFlight else { return }
        await pendingDictations.drain()
      }
    }
  }

  private func recordMeasurement(
    _ stage: DictationRuntimeMeasurements.Stage,
    at instant: ContinuousClock.Instant,
    captureID: UUID
  ) {
    guard latestMeasurementCaptureID == captureID else { return }
    let updated = latestRuntimeMeasurements.recording(stage, at: instant)
    guard updated != latestRuntimeMeasurements else { return }
    latestRuntimeMeasurements = updated
    publishDiagnostics(captureID: captureID)
  }

  private func overlay(
    _ measurements: DictationRuntimeMeasurements,
    captureID: UUID
  ) {
    guard latestMeasurementCaptureID == captureID else { return }
    let updated = latestRuntimeMeasurements.overlaying(measurements)
    guard updated != latestRuntimeMeasurements else { return }
    latestRuntimeMeasurements = updated
    publishDiagnostics(captureID: captureID)
  }

  private func recordFailureIfMissing(
    _ failure: DictationRuntimeMeasurements.Failure,
    captureID: UUID
  ) {
    guard latestMeasurementCaptureID == captureID,
      latestRuntimeMeasurements.failure == nil
    else { return }
    latestRuntimeMeasurements = latestRuntimeMeasurements.recording(failure: failure)
    publishDiagnostics(captureID: captureID)
  }

  private func startupFailure(for error: Error) -> DictationRuntimeMeasurements.Failure? {
    if error is CancellationError { return nil }
    if let failure = error as? DictationFailure {
      switch failure {
      case .permissionDenied: return .permissionDenied
      default: break
      }
    }
    if error is StreamingDictationProcessorError { return .processingFailure }
    return .sourceStartupFailure
  }

  private func resolveMeasurements(
    outcome: DictationTerminalOutcome,
    diagnosticFailure: DictationRuntimeMeasurements.Failure? = nil,
    failureStage: DictationPipelineStage?,
    captureID: UUID
  ) {
    guard latestMeasurementCaptureID == captureID else { return }
    switch outcome {
    case .saved:
      latestRuntimeMeasurements = latestRuntimeMeasurements.resolving(
        outcome: .succeeded,
        failure: nil
      )
    case .noSpeech:
      latestRuntimeMeasurements = latestRuntimeMeasurements.resolving(
        outcome: .failed,
        failure: .noSpeech
      )
    case .cancelled:
      latestRuntimeMeasurements = latestRuntimeMeasurements.resolving(
        outcome: .cancelled,
        failure: nil
      )
    case .failed:
      let existing = latestRuntimeMeasurements.failure
      let stageFailure: DictationRuntimeMeasurements.Failure?
      switch failureStage {
      case .save: stageFailure = .persistenceFailure
      case .organize: stageFailure = .routingFailure
      case .polish: stageFailure = .processingFailure
      case .capture, nil: stageFailure = nil
      }
      latestRuntimeMeasurements = latestRuntimeMeasurements.resolving(
        outcome: .failed,
        failure: diagnosticFailure ?? stageFailure ?? existing
      )
    }
    publishDiagnostics(captureID: captureID)
  }

  private func freezeMeasurements(captureID: UUID) {
    guard latestMeasurementCaptureID == captureID else { return }
    latestRuntimeMeasurements = latestRuntimeMeasurements.terminal()
    publishDiagnostics(captureID: captureID)
  }

  private func publishDiagnostics(captureID: UUID) {
    guard latestMeasurementCaptureID == captureID,
      latestRuntimeMeasurements.outcome != nil,
      let diagnosticObserver
    else { return }
    let diagnostics = latestRuntimeMeasurements.diagnostics
    guard diagnostics != lastPublishedDiagnostics else { return }
    latestDiagnosticRevision &+= 1
    lastPublishedDiagnostics = diagnostics
    diagnosticObserver(DictationDiagnosticObservation(
      captureID: captureID,
      revision: latestDiagnosticRevision,
      diagnostics: diagnostics
    ))
  }

  private func message(for error: Error) -> String {
    if case StreamingDictationProcessorError.noSpeech = error {
      return "No speech detected."
    }
    if case StreamingDictationProcessorError.finalizationTimedOut = error {
      return "Transcription timed out. Nothing was saved."
    }
    if case StreamingDictationProcessorError.incompleteTranscript = error {
      return "Transcription did not finish. Nothing was saved."
    }
    return (error as NSError).localizedDescription
  }

  private func completeShortcutSession(_ id: UUID) {
    guard activeShortcutSessions.remove(id) != nil else { return }
    let waiters = shortcutTerminalWaiters.removeValue(forKey: id) ?? []
    waiters.forEach { $0.resume() }
  }

  private func setPhase(_ phase: DictationPhase) {
    if let pipelineStage = pipelineStage(for: phase), var capture {
      capture.pipelineStage = pipelineStage
      self.capture = capture
    }
    guard self.phase != phase else { return }
    self.phase = phase
    if let capture {
      recordMeasurement(.phasePublished, at: clock.now(), captureID: capture.id)
    }
    eventObserver?(DictationCoordinatorEvent(
      phase: phase,
      terminal: nil,
      context: currentContext()
    ))
  }

  private func publishTerminal(
    phase: DictationPhase,
    outcome: DictationTerminalOutcome,
    context: DictationCoordinatorContext? = nil
  ) {
    self.phase = phase
    if let id = context?.sessionID {
      lastTerminalOutcome = (id, outcome)
    }
    eventObserver?(DictationCoordinatorEvent(
      phase: phase,
      terminal: outcome,
      context: context
    ))
    let waiters = terminalWaiters
    terminalWaiters.removeAll()
    waiters.forEach { $0.resume() }
  }

  private func inferredTerminalOutcome(for phase: DictationPhase) -> DictationTerminalOutcome {
    if case .failed(let message) = phase {
      return .failed(message)
    }
    return .cancelled
  }

  private func pipelineStage(for phase: DictationPhase) -> DictationPipelineStage? {
    switch phase {
    case .arming, .listening, .finalizing:
      return .capture
    case .cleaning:
      return .polish
    case .routing:
      return .organize
    case .saved:
      return .save
    case .idle, .failed:
      return nil
    }
  }

  private func currentContext() -> DictationCoordinatorContext? {
    if let capture {
      return contextForCapture(capture)
    }
    return nil
  }

  private func contextForCapture(
    _ capture: Capture,
    failureStage: DictationPipelineStage? = nil,
    failureProvenance: DictationFailureProvenance? = nil
  ) -> DictationCoordinatorContext {
    DictationCoordinatorContext(
      sessionID: capture.id,
      mode: capture.mode,
      destination: capture.destination,
      pipelineStage: capture.pipelineStage,
      cleanupOutcome: capture.cleanupOutcome,
      cleanupFallbackProvenance: capture.cleanupFallbackProvenance,
      failureStage: failureStage,
      failureProvenance: failureProvenance
    )
  }
}
