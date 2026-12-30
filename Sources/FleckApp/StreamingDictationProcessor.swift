import Foundation
import FleckCore

enum StreamingDictationProcessorError: Error, Equatable {
  case noSpeech
  case finalizationTimedOut
  case incompleteTranscript
  case captureContextMismatch
  case recognitionContextMismatch
  case recognitionContextRejected
}

@MainActor
private final class ProcessorMeasurementRecorder {
  enum Stage: Equatable {
    case processorStarted
    case sourceStartRequested
    case firstMeaningfulPartial
    case stopRequested
    case asrFinal
    case dictionaryCompleted
    case cleanupDecisionCompleted
    case cancellationRequested
    case cancellationDrained
  }

  private var integrity: DictationRuntimeMeasurements.Integrity = .valid
  private var lastAcceptedAt: ContinuousClock.Instant?
  private var processorStartedAt: ContinuousClock.Instant?
  private var sourceStartRequestedAt: ContinuousClock.Instant?
  private var firstMeaningfulPartialAt: ContinuousClock.Instant?
  private var stopRequestedAt: ContinuousClock.Instant?
  private var asrFinalAt: ContinuousClock.Instant?
  private var dictionaryCompletedAt: ContinuousClock.Instant?
  private var cleanupDecisionCompletedAt: ContinuousClock.Instant?
  private var cancellationRequestedAt: ContinuousClock.Instant?
  private var cancellationDrainedAt: ContinuousClock.Instant?
  private var supplementalMeasurements = DictationRuntimeMeasurements.empty
  private var isTerminal = false

  func record(_ stage: Stage, at instant: ContinuousClock.Instant) {
    guard !isTerminal, integrity == .valid, value(for: stage) == nil else { return }
    if cancellationRequestedAt != nil,
      stage != .cancellationRequested,
      stage != .cancellationDrained
    {
      return
    }
    if let lastAcceptedAt, instant < lastAcceptedAt {
      integrity = .nonMonotonicClock
      return
    }
    if stage == .cancellationDrained, cancellationRequestedAt == nil { return }
    assign(instant, to: stage)
    lastAcceptedAt = instant
  }

  func overlay(_ measurements: DictationRuntimeMeasurements) {
    guard !isTerminal else { return }
    supplementalMeasurements = supplementalMeasurements.overlaying(measurements)
  }

  func record(outcome: DictationRuntimeMeasurements.Outcome) {
    guard !isTerminal else { return }
    supplementalMeasurements = supplementalMeasurements.recording(outcome: outcome)
  }

  func record(failure: DictationRuntimeMeasurements.Failure) {
    guard !isTerminal else { return }
    supplementalMeasurements = supplementalMeasurements.recording(failure: failure)
  }

  func terminal() {
    isTerminal = true
  }

  var snapshot: DictationRuntimeMeasurements {
    var result = DictationRuntimeMeasurements(
      integrity: integrity,
      processorStartedAt: processorStartedAt,
      sourceStartRequestedAt: sourceStartRequestedAt,
      firstMeaningfulPartialAt: firstMeaningfulPartialAt,
      stopRequestedAt: stopRequestedAt,
      asrFinalAt: asrFinalAt,
      dictionaryCompletedAt: dictionaryCompletedAt,
      cleanupDecisionCompletedAt: cleanupDecisionCompletedAt,
      cancellationRequestedAt: cancellationRequestedAt,
      cancellationDrainedAt: cancellationDrainedAt
    )
    result = result.overlaying(supplementalMeasurements)
    return isTerminal ? result.terminal() : result
  }

  private func value(for stage: Stage) -> ContinuousClock.Instant? {
    switch stage {
    case .processorStarted: processorStartedAt
    case .sourceStartRequested: sourceStartRequestedAt
    case .firstMeaningfulPartial: firstMeaningfulPartialAt
    case .stopRequested: stopRequestedAt
    case .asrFinal: asrFinalAt
    case .dictionaryCompleted: dictionaryCompletedAt
    case .cleanupDecisionCompleted: cleanupDecisionCompletedAt
    case .cancellationRequested: cancellationRequestedAt
    case .cancellationDrained: cancellationDrainedAt
    }
  }

  private func assign(_ instant: ContinuousClock.Instant, to stage: Stage) {
    switch stage {
    case .processorStarted: processorStartedAt = instant
    case .sourceStartRequested: sourceStartRequestedAt = instant
    case .firstMeaningfulPartial: firstMeaningfulPartialAt = instant
    case .stopRequested: stopRequestedAt = instant
    case .asrFinal: asrFinalAt = instant
    case .dictionaryCompleted: dictionaryCompletedAt = instant
    case .cleanupDecisionCompleted: cleanupDecisionCompletedAt = instant
    case .cancellationRequested: cancellationRequestedAt = instant
    case .cancellationDrained: cancellationDrainedAt = instant
    }
  }
}

@MainActor
final class StreamingDictationProcessor: DictationProcessing {
  typealias SourceFactory =
    @MainActor (DictationProcessingConfiguration) async throws -> any StreamingSpeechSource
  typealias RecognitionContextAcknowledger = @MainActor (
    DictationProcessingConfiguration
  ) async throws -> DictationRecognitionContextAcknowledgement

  typealias DictionarySnapshot = @MainActor () async throws -> PersonalDictionaryPublishedSnapshot

  private let makeSource: SourceFactory
  private let dictionarySnapshot: DictionarySnapshot?
  private let recognitionContextAcknowledgement: RecognitionContextAcknowledger?
  private let dictionaryResolver: any TranscriptDictionaryResolving
  private let cleaner: any IncrementalDictationCleaning
  private let runtime: LocalDictationRuntime?
  private let clock: DictationClock
  private let budget: DictationProcessingBudget
  private let finalizationStartGate: (@MainActor @Sendable () async -> Void)?
  private let onCancellationInvalidated: (@MainActor @Sendable () -> Void)?
  private let onCancellationDrained: (@MainActor @Sendable () -> Void)?
  private var latestStartupCaptureID: UUID?
  private var latestStartupMeasurements = DictationRuntimeMeasurements.empty

  init(
    makeSource: @escaping SourceFactory,
    recognitionContextAcknowledgement: RecognitionContextAcknowledger? = nil,
    dictionaryResolver: any TranscriptDictionaryResolving,
    cleaner: any IncrementalDictationCleaning,
    runtime: LocalDictationRuntime?,
    dictionarySnapshot: DictionarySnapshot? = nil,
    clock: DictationClock = .live,
    budget: DictationProcessingBudget = .production,
    finalizationStartGate: (@MainActor @Sendable () async -> Void)? = nil,
    onCancellationInvalidated: (@MainActor @Sendable () -> Void)? = nil,
    onCancellationDrained: (@MainActor @Sendable () -> Void)? = nil
  ) {
    self.makeSource = makeSource
    self.dictionarySnapshot = dictionarySnapshot
    self.recognitionContextAcknowledgement = recognitionContextAcknowledgement
    self.dictionaryResolver = dictionaryResolver
    self.cleaner = cleaner
    self.runtime = runtime
    self.clock = clock
    self.budget = budget
    self.finalizationStartGate = finalizationStartGate
    self.onCancellationInvalidated = onCancellationInvalidated
    self.onCancellationDrained = onCancellationDrained
  }

  var preparesDictionaryDuringCapture: Bool { dictionarySnapshot != nil }

  func prepare(for intent: DictationPreparationIntent) async {
    await runtime?.prepare(for: intent)
  }

  func handle(_ signal: DictationRuntimeSignal) async {
    await runtime?.handle(signal)
  }

  func runtimeMeasurements(for captureID: UUID) -> DictationRuntimeMeasurements {
    guard latestStartupCaptureID == captureID else { return .empty }
    return latestStartupMeasurements
  }

  func begin(
    configuration: DictationProcessingConfiguration,
    level: @escaping @MainActor @Sendable (Float) -> Void
  ) async throws -> any DictationProcessingSession {
    try await begin(
      configuration: configuration,
      level: level,
      startAuthorized: { true },
      requiresCaptureContext: false
    )
  }

  func begin(
    configuration: DictationProcessingConfiguration,
    level: @escaping @MainActor @Sendable (Float) -> Void,
    startAuthorized: @escaping @MainActor @Sendable () -> Bool
  ) async throws -> any DictationProcessingSession {
    try await begin(
      configuration: configuration,
      level: level,
      startAuthorized: startAuthorized,
      requiresCaptureContext: true
    )
  }

  private func begin(
    configuration: DictationProcessingConfiguration,
    level: @escaping @MainActor @Sendable (Float) -> Void,
    startAuthorized: @escaping @MainActor @Sendable () -> Bool,
    requiresCaptureContext: Bool
  ) async throws -> any DictationProcessingSession {
    let measurements = ProcessorMeasurementRecorder()
    measurements.record(.processorStarted, at: clock.now())
    latestStartupCaptureID = configuration.captureID
    latestStartupMeasurements = measurements.snapshot
    if requiresCaptureContext, configuration.captureContext == nil, dictionarySnapshot == nil {
      measurements.record(outcome: .failed)
      measurements.record(failure: .processingFailure)
      updateStartupMeasurements(measurements.snapshot, captureID: configuration.captureID)
      throw StreamingDictationProcessorError.captureContextMismatch
    }
    do {
      try authorizeStart(startAuthorized)
      try validate(configuration)
    } catch {
      measurements.record(outcome: error is CancellationError ? .cancelled : .failed)
      if !(error is CancellationError) { measurements.record(failure: .processingFailure) }
      updateStartupMeasurements(measurements.snapshot, captureID: configuration.captureID)
      throw error
    }
    let pinnedDictionary = configuration.captureContext == nil
      ? dictionarySnapshot.map { CaptureDictionary(configuration: configuration, load: $0) }
      : nil
    let source: any StreamingSpeechSource
    do {
      source = try await makeSource(configuration)
    } catch {
      pinnedDictionary?.cancel()
      measurements.record(outcome: error is CancellationError ? .cancelled : .failed)
      if !(error is CancellationError) {
        measurements.record(failure: sourceStartupFailure(for: error))
      }
      updateStartupMeasurements(measurements.snapshot, captureID: configuration.captureID)
      throw error
    }
    do {
      try authorizeStart(startAuthorized)
      let acknowledgement: DictationRecognitionContextAcknowledgement?
      if let context = configuration.captureContext {
        acknowledgement = try await recognitionContextAcknowledgement?(configuration)
          ?? .unsupported(context)
        try authorizeStart(startAuthorized)
        guard acknowledgement?.context == context else {
          throw StreamingDictationProcessorError.recognitionContextMismatch
        }
        if case .rejected? = acknowledgement {
          throw StreamingDictationProcessorError.recognitionContextRejected
        }
      } else {
        acknowledgement = nil
      }
      let callbackBuffer = StreamingDictationCallbackBuffer()
      try authorizeStart(startAuthorized)
      measurements.record(.sourceStartRequested, at: clock.now())
      try await source.start(
        provisional: { callbackBuffer.provisional($0, receivedAt: self.clock.now()) },
        level: level,
        failure: { callbackBuffer.failure($0) }
      )
      measurements.overlay(source.runtimeMeasurements)
      updateStartupMeasurements(measurements.snapshot, captureID: configuration.captureID)
      return StreamingDictationSession(
        configuration: configuration,
        source: source,
        callbackBuffer: callbackBuffer,
        measurements: measurements,
        captureContext: configuration.captureContext,
        pinnedDictionary: pinnedDictionary,
        recognitionContextAcknowledgement: acknowledgement,
        dictionaryResolver: dictionaryResolver,
        cleaner: cleaner,
        runtime: runtime,
        clock: clock,
        budget: budget,
        finalizationStartGate: finalizationStartGate,
        onCancellationInvalidated: onCancellationInvalidated,
        onCancellationDrained: onCancellationDrained
      )
    } catch {
      pinnedDictionary?.cancel()
      measurements.overlay(source.runtimeMeasurements)
      measurements.record(outcome: error is CancellationError ? .cancelled : .failed)
      if !(error is CancellationError) {
        let failure: DictationRuntimeMeasurements.Failure =
          measurements.snapshot.sourceStartRequestedAt == nil
            ? .processingFailure
            : sourceStartupFailure(for: error)
        measurements.record(failure: failure)
      }
      updateStartupMeasurements(measurements.snapshot, captureID: configuration.captureID)
      await source.releaseResources()
      measurements.overlay(source.runtimeMeasurements)
      updateStartupMeasurements(measurements.snapshot, captureID: configuration.captureID)
      throw error
    }
  }

  private func updateStartupMeasurements(
    _ measurements: DictationRuntimeMeasurements,
    captureID: UUID
  ) {
    guard latestStartupCaptureID == captureID else { return }
    latestStartupMeasurements = measurements
  }

  private func sourceStartupFailure(
    for error: Error
  ) -> DictationRuntimeMeasurements.Failure {
    guard let failure = error as? DictationFailure else { return .sourceStartupFailure }
    return failure == .permissionDenied ? .permissionDenied : .sourceStartupFailure
  }

  private func authorizeStart(
    _ startAuthorized: @MainActor @Sendable () -> Bool
  ) throws {
    guard !Task.isCancelled, startAuthorized() else { throw CancellationError() }
  }

  private func validate(_ configuration: DictationProcessingConfiguration) throws {
    guard let context = configuration.captureContext else { return }
    guard configuration.captureID == context.captureID,
      configuration.captureGeneration == context.generation,
      configuration.engine == context.speechEngine,
      configuration.recognitionContext.locale.identifier == context.localeIdentifier,
      configuration.recognitionContext.contextualStrings
        == context.compiledDictionary.recognitionStrings
    else {
      throw StreamingDictationProcessorError.captureContextMismatch
    }
  }
}

@MainActor
fileprivate final class StreamingDictationCallbackBuffer {
  private var provisionalTexts: [(text: String, receivedAt: ContinuousClock.Instant)] = []
  private var sourceFailure: Error?
  private weak var session: StreamingDictationSession?

  func provisional(_ text: String, receivedAt: ContinuousClock.Instant) {
    guard sourceFailure == nil else { return }
    if let session {
      session.receiveProvisional(text, receivedAt: receivedAt)
    } else {
      provisionalTexts.append((text, receivedAt))
    }
  }

  func failure(_ error: Error) {
    guard sourceFailure == nil else { return }
    sourceFailure = error
    session?.receiveFailure(error)
  }

  func attach(to session: StreamingDictationSession) {
    self.session = session
    let buffered = provisionalTexts
    provisionalTexts.removeAll(keepingCapacity: false)
    buffered.forEach { session.receiveProvisional($0.text, receivedAt: $0.receivedAt) }
    if let sourceFailure {
      session.receiveFailure(sourceFailure)
    }
  }
}

@MainActor
final class StreamingDictationSession: DictationProcessingSession {
  private let source: any StreamingSpeechSource
  private let engine: DictationSpeechEngine
  private let measurements: ProcessorMeasurementRecorder
  private let captureContext: LocalWritingCaptureContext?
  private let pinnedDictionary: CaptureDictionary?
  private let recognitionContextAcknowledgement: DictationRecognitionContextAcknowledgement?
  private let dictionaryResolver: any TranscriptDictionaryResolving
  private let cleaner: any IncrementalDictationCleaning
  private let runtime: LocalDictationRuntime?
  private let clock: DictationClock
  private let budget: DictationProcessingBudget
  private let finalizationStartGate: (@MainActor @Sendable () async -> Void)?
  private let onCancellationInvalidated: (@MainActor @Sendable () -> Void)?
  private let onCancellationDrained: (@MainActor @Sendable () -> Void)?
  private let updateStream: AsyncThrowingStream<DictationTextUpdate, Error>
  private let continuation: AsyncThrowingStream<DictationTextUpdate, Error>.Continuation
  private var transcriptState = StreamingTranscriptState()
  private var latestMeaningfulHypothesis: String?
  private var finalizationTask: Task<DictationProcessingResult, Error>?
  private var cancellationTask: Task<Void, Never>?
  private var isCancelled = false
  private var isTerminal = false
  private var terminalSourceFailure: Error?
  private var failureDraft: String?
  private var recognitionRetry: DictationRecognitionRetry?

  var recoverableTranscript: String? {
    guard !isCancelled else { return nil }
    return failureDraft ?? source.recoverableTranscript ?? latestMeaningfulHypothesis
  }

  func takeRecognitionRetry() -> DictationRecognitionRetry? {
    guard !isCancelled else { return nil }
    defer { recognitionRetry = nil }
    return recognitionRetry ?? source.takeRecognitionRetry()
  }
  private enum SourceTerminalization: Equatable {
    case open
    case finished
    case cancelled
  }
  private var sourceTerminalization: SourceTerminalization = .open
  private var generation: UInt64 = 0

  fileprivate init(
    configuration: DictationProcessingConfiguration,
    source: any StreamingSpeechSource,
    callbackBuffer: StreamingDictationCallbackBuffer,
    measurements: ProcessorMeasurementRecorder,
    captureContext: LocalWritingCaptureContext?,
    pinnedDictionary: CaptureDictionary?,
    recognitionContextAcknowledgement: DictationRecognitionContextAcknowledgement?,
    dictionaryResolver: any TranscriptDictionaryResolving,
    cleaner: any IncrementalDictationCleaning,
    runtime: LocalDictationRuntime?,
    clock: DictationClock,
    budget: DictationProcessingBudget,
    finalizationStartGate: (@MainActor @Sendable () async -> Void)? = nil,
    onCancellationInvalidated: (@MainActor @Sendable () -> Void)? = nil,
    onCancellationDrained: (@MainActor @Sendable () -> Void)? = nil
  ) {
    self.engine = configuration.engine
    self.source = source
    self.measurements = measurements
    self.captureContext = captureContext
    self.pinnedDictionary = pinnedDictionary
    self.recognitionContextAcknowledgement = recognitionContextAcknowledgement
    self.dictionaryResolver = dictionaryResolver
    self.cleaner = cleaner
    self.runtime = runtime
    self.clock = clock
    self.budget = budget
    self.finalizationStartGate = finalizationStartGate
    self.onCancellationInvalidated = onCancellationInvalidated
    self.onCancellationDrained = onCancellationDrained
    var capturedContinuation: AsyncThrowingStream<DictationTextUpdate, Error>.Continuation!
    updateStream = AsyncThrowingStream { capturedContinuation = $0 }
    continuation = capturedContinuation
    callbackBuffer.attach(to: self)
  }

  var updates: AsyncThrowingStream<DictationTextUpdate, Error> {
    updateStream
  }

  var runtimeMeasurements: DictationRuntimeMeasurements {
    measurements.overlay(source.runtimeMeasurements)
    return measurements.snapshot
  }

  func finish(stopOrigin: DictationStopOrigin) async throws -> DictationProcessingResult {
    if let finalizationTask {
      return try await awaitFinalization(finalizationTask)
    }
    guard !isCancelled, !isTerminal, cancellationTask == nil else {
      throw CancellationError()
    }
    if let terminalSourceFailure {
      measurements.overlay(source.runtimeMeasurements)
      measurements.record(outcome: .failed)
      measurements.record(failure: .sourceFailure)
      await cancel()
      throw terminalSourceFailure
    }

    // Capture the stop boundary before any task suspension or source finalization.
    let stopInstant = clock.now()
    measurements.record(.stopRequested, at: stopInstant)
    let insertionDeadline = stopOrigin.instant.advanced(by: budget.insertion)
    let deadline = DictationDeadline(
      stopInstant: stopOrigin.instant,
      insertionDeadline: insertionDeadline,
      cleanupBudget: budget.cleanup
    )
    let task = Task { @MainActor [weak self] in
      guard let self else { throw CancellationError() }
      if let finalizationStartGate = self.finalizationStartGate {
        await finalizationStartGate()
      }
      return try await self.runFinalization(
        deadline: deadline,
        stopOrigin: stopOrigin
      )
    }
    finalizationTask = task
    return try await awaitFinalization(task)
  }

  private func awaitFinalization(
    _ task: Task<DictationProcessingResult, Error>
  ) async throws -> DictationProcessingResult {
    do {
      return try await task.value
    } catch {
      guard let terminalSourceFailure else { throw error }
      finalizationTask = nil
      measurements.overlay(source.runtimeMeasurements)
      measurements.record(outcome: .failed)
      measurements.record(failure: .sourceFailure)
      await cancel()
      throw terminalSourceFailure
    }
  }

  func cancel() async {
    if let cancellationTask {
      await cancellationTask.value
      return
    }
    guard !isTerminal else { return }

    // This actor turn is the cancellation winner. No suspension occurs between
    // invalidation and storing the shared task.
    measurements.overlay(source.runtimeMeasurements)
    measurements.record(.cancellationRequested, at: clock.now())
    measurements.record(outcome: .cancelled)
    isCancelled = true
    failureDraft = nil
    recognitionRetry?.audio.discard()
    recognitionRetry = nil
    latestMeaningfulHypothesis = nil
    generation &+= 1
    continuation.finish()
    onCancellationInvalidated?()

    let task: Task<Void, Never> = Task { @MainActor [weak self] in
      guard let self else { return }
      await self.completeCancellation()
    }
    cancellationTask = task
    await task.value
  }

  fileprivate func receiveProvisional(
    _ text: String,
    receivedAt: ContinuousClock.Instant
  ) {
    guard !isCancelled, !isTerminal else { return }
    generation &+= 1
    guard let update = try? transcriptState.accept(
      generation: generation,
      fullText: text
    ) else { return }
    guard !isCancelled, !isTerminal else { return }
    if text.contains(where: { !$0.isWhitespace }) {
      latestMeaningfulHypothesis = text
      measurements.record(.firstMeaningfulPartial, at: receivedAt)
    }
    continuation.yield(update)
  }

  fileprivate func receiveFailure(_ error: Error) {
    guard !isCancelled, !isTerminal, terminalSourceFailure == nil else { return }
    terminalSourceFailure = error
    generation &+= 1
    continuation.finish(throwing: error)
  }

  private func completeCancellation() async {
    finalizationTask?.cancel()
    pinnedDictionary?.cancel()
    if sourceTerminalization == .open {
      sourceTerminalization = .cancelled
      // Apple Speech may suspend finish() on its session continuation. The
      // source's cancel() owns the physical release and unblocks that finish.
      await source.cancel()
    }
    if let finalizationTask {
      _ = try? await finalizationTask.value
    }
    measurements.overlay(source.runtimeMeasurements)
    measurements.record(.cancellationDrained, at: clock.now())
    onCancellationDrained?()
    measurements.terminal()
    markTerminal()
  }

  private func runFinalization(
    deadline: DictationDeadline,
    stopOrigin: DictationStopOrigin
  ) async throws -> DictationProcessingResult {
    do {
      let result = try await finalizeBody(
        deadline: deadline,
        stopOrigin: stopOrigin
      )
      try Task.checkCancellation()
      try throwIfSourceFailed()
      guard !isCancelled, !isTerminal else {
        throw CancellationError()
      }
      measurements.overlay(source.runtimeMeasurements)
      markTerminal()
      try Task.checkCancellation()
      return result
    } catch {
      measurements.overlay(source.runtimeMeasurements)
      if error is CancellationError {
        measurements.record(outcome: .cancelled)
      } else {
        measurements.record(outcome: .failed)
        measurements.record(failure: processingFailure(for: error))
      }
      if terminalSourceFailure != nil {
        throw error
      }
      markTerminal()
      throw error
    }
  }

  private func finalizeBody(
    deadline: DictationDeadline,
    stopOrigin: DictationStopOrigin
  ) async throws -> DictationProcessingResult {
    try Task.checkCancellation()
    try throwIfSourceFailed()

    let recognitionStart = measurements.snapshot.sourceStartRequestedAt ?? deadline.stopInstant
    let activeSpeechDuration = stopOrigin.storedAudioDuration
      ?? recognitionStart.duration(to: deadline.stopInstant)
    let recognitionTimeout = budget.recognitionTimeout(engine: engine, captureDuration: activeSpeechDuration)
    let rawText: String?
    let preparationDelay: Duration
    do {
      preparationDelay = try await source.prepareToFinish()
      let returnedText = try await runWithinDictationDeadline(after: recognitionTimeout) { [source] in
        try await source.finish(stopOrigin: stopOrigin)
      }
      try Task.checkCancellation()
      try throwIfSourceFailed()
      measurements.overlay(source.runtimeMeasurements)
      measurements.record(.asrFinal, at: clock.now())
      rawText = returnedText
      if sourceTerminalization == .open {
        sourceTerminalization = .finished
      }
    } catch DictationDeadlineExceeded.expired {
      failureDraft = source.recoverableTranscript ?? latestMeaningfulHypothesis
      if failureDraft == nil { recognitionRetry = source.takeRecognitionRetry() }
      if sourceTerminalization == .open {
        sourceTerminalization = .cancelled
        _ = try? await runWithinDictationDeadline(after: .milliseconds(250)) { [source] in
          await source.cancel()
        }
      }
      measurements.record(failure: .sourceFailure)
      throw StreamingDictationProcessorError.finalizationTimedOut
    } catch {
      if !isCancelled, !(error is CancellationError) {
        failureDraft = source.recoverableTranscript ?? latestMeaningfulHypothesis
        if failureDraft == nil { recognitionRetry = source.takeRecognitionRetry() }
      }
      if sourceTerminalization == .open {
        if terminalSourceFailure == nil {
          sourceTerminalization = .finished
        }
      }
      measurements.overlay(source.runtimeMeasurements)
      if !(error is CancellationError) {
        measurements.record(outcome: .failed)
        measurements.record(failure: .sourceFailure)
      }
      throw error
    }

    try Task.checkCancellation()
    try throwIfSourceFailed()
    guard let rawText, !rawText.isEmpty else {
      throw StreamingDictationProcessorError.noSpeech
    }

    let captureContext = captureContext ?? pinnedDictionary?.context
    pinnedDictionary?.cancel()
    if pinnedDictionary != nil, captureContext == nil {
      measurements.record(.dictionaryCompleted, at: clock.now())
      return rawRecoveryResult(rawText, vocabularyUnavailable: true)
    }
    let resolution: PersonalDictionaryResolution
    do {
      if let captureContext {
        resolution = try await dictionaryResolver.resolve(
          rawText,
          context: captureContext
        )
        guard resolution.dictionaryRevision == captureContext.dictionaryRevision,
          resolution.dictionaryContentDigest == captureContext.dictionaryContentDigest
        else {
          throw StreamingDictationProcessorError.captureContextMismatch
        }
      } else {
        resolution = try await dictionaryResolver.resolve(rawText)
      }
    } catch {
      try Task.checkCancellation()
      measurements.record(.dictionaryCompleted, at: clock.now())
      return rawRecoveryResult(rawText, vocabularyUnavailable: true)
    }
    try Task.checkCancellation()
    measurements.record(.dictionaryCompleted, at: clock.now())

    let request = IncrementalCleanupRequest(
      baseline: resolution.baseline,
      protectedForms: resolution.protectedForms,
      replacements: resolution.replacements,
      deadline: deadline.cleanupDeadline.advanced(by: preparationDelay + source.fallbackRecognitionDuration),
      releasedAt: deadline.stopInstant
    )
    let decision = try await cleaner.clean(request)
    try Task.checkCancellation()
    measurements.record(.cleanupDecisionCompleted, at: clock.now())

    switch decision {
    case .accepted(let text):
      return DictationProcessingResult(
        rawTranscript: rawText,
        dictionaryBaseline: resolution.baseline,
        cleanedTranscript: text,
        insertedText: text,
        cleanupOutcome: .cleaned,
        measurements: runtimeMeasurements,
        captureContext: captureContext,
        recognitionContextAcknowledgement: recognitionContextAcknowledgement,
        protectedDictionaryForms: resolution.protectedForms,
        appliedDictionaryEntryIDs: resolution.appliedEntryIDs,
        vocabularySwaps: resolution.vocabularySwaps,
        trustedRoutingText: resolution.trustedRoutingText
      )
    case .baseline:
      return DictationProcessingResult(
        rawTranscript: rawText,
        dictionaryBaseline: resolution.baseline,
        cleanedTranscript: nil,
        insertedText: resolution.baseline,
        cleanupOutcome: .usedRaw,
        measurements: runtimeMeasurements,
        captureContext: captureContext,
        recognitionContextAcknowledgement: recognitionContextAcknowledgement,
        protectedDictionaryForms: resolution.protectedForms,
        appliedDictionaryEntryIDs: resolution.appliedEntryIDs,
        vocabularySwaps: resolution.vocabularySwaps,
        trustedRoutingText: resolution.trustedRoutingText
      )
    case .serviceFallback:
      return DictationProcessingResult(
        rawTranscript: rawText,
        dictionaryBaseline: resolution.baseline,
        cleanedTranscript: nil,
        insertedText: resolution.baseline,
        cleanupOutcome: .usedRaw,
        cleanupFallbackProvenance: .serviceFallback,
        measurements: runtimeMeasurements,
        captureContext: captureContext,
        recognitionContextAcknowledgement: recognitionContextAcknowledgement,
        protectedDictionaryForms: resolution.protectedForms,
        appliedDictionaryEntryIDs: resolution.appliedEntryIDs,
        vocabularySwaps: resolution.vocabularySwaps,
        trustedRoutingText: resolution.trustedRoutingText
      )
    }
  }

  private func rawRecoveryResult(
    _ rawText: String,
    vocabularyUnavailable: Bool
  ) -> DictationProcessingResult {
    DictationProcessingResult(
      rawTranscript: rawText,
      dictionaryBaseline: nil,
      cleanedTranscript: nil,
      insertedText: rawText,
      cleanupOutcome: .usedRaw,
      measurements: runtimeMeasurements,
      captureContext: captureContext,
      recognitionContextAcknowledgement: recognitionContextAcknowledgement,
      vocabularyUnavailable: vocabularyUnavailable
    )
  }

  private func throwIfSourceFailed() throws {
    if let terminalSourceFailure { throw terminalSourceFailure }
  }

  private func processingFailure(for error: Error) -> DictationRuntimeMeasurements.Failure {
    if (error as? StreamingDictationProcessorError) == .noSpeech { return .noSpeech }
    if terminalSourceFailure != nil { return .sourceFailure }
    return .processingFailure
  }

  private func markTerminal() {
    pinnedDictionary?.cancel()
    guard !isTerminal else { return }
    isTerminal = true
    latestMeaningfulHypothesis = nil
    generation &+= 1
    continuation.finish()
  }
}

@MainActor
private final class CaptureDictionary {
  private(set) var context: LocalWritingCaptureContext?
  private var task: Task<Void, Never>?

  init(
    configuration: DictationProcessingConfiguration,
    load: @escaping StreamingDictationProcessor.DictionarySnapshot
  ) {
    task = Task { @MainActor [weak self] in
      guard !Task.isCancelled, let published = try? await load(), !Task.isCancelled else {
        return
      }
      self?.context = try? LocalWritingCaptureContext(
        captureID: configuration.captureID,
        generation: configuration.captureGeneration,
        localeIdentifier: published.compiled.localeIdentifier,
        speechEngine: configuration.engine,
        publishedSnapshot: published
      )
    }
  }

  func cancel() {
    task?.cancel()
    task = nil
  }
}
